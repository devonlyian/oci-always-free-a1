#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TERRAFORM_DIR="$ROOT_DIR/terraform"
ENV_FILE="$ROOT_DIR/.env"
OCI_CONFIG_FILE="${OCI_CONFIG_FILE:-$HOME/.oci/config}"

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

fail() {
  log "ERROR: $*"
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "필수 명령이 없습니다: $1"
}

config_value() {
  local profile="$1"
  local key="$2"

  awk -F '=' -v profile="[$profile]" -v key="$key" '
    $0 == profile { in_profile = 1; next }
    /^\[/ { in_profile = 0 }
    in_profile && $1 ~ "^[[:space:]]*" key "[[:space:]]*$" {
      value = $2
      sub(/^[[:space:]]+/, "", value)
      sub(/[[:space:]]+$/, "", value)
      print value
      exit
    }
  ' "$OCI_CONFIG_FILE"
}

load_env() {
  if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
  fi
}

oci_cmd() {
  oci --profile "$OCI_PROFILE" --region "$OCI_REGION" "$@"
}

wait_for_controller_ip() {
  local instance_id="$1"
  local public_ip=""
  local vnic_id=""
  local attempt=1

  while [[ $attempt -le 30 ]]; do
    vnic_id="$(
      oci_cmd compute instance list-vnics \
        --compartment-id "$COMPARTMENT_OCID" \
        --instance-id "$instance_id" \
        --all | jq -r '.data[0].id // empty'
    )"

    if [[ -n "$vnic_id" ]]; then
      public_ip="$(
        oci_cmd network vnic get \
          --vnic-id "$vnic_id" | jq -r '.data."public-ip" // empty'
      )"
    fi

    if [[ -n "$public_ip" ]]; then
      printf '%s\n' "$public_ip"
      return 0
    fi

    sleep 10
    attempt=$((attempt + 1))
  done

  return 1
}

main() {
  load_env
  require_cmd terraform
  require_cmd oci
  require_cmd jq

  OCI_PROFILE="${OCI_PROFILE:-DEFAULT}"
  [[ -f "$OCI_CONFIG_FILE" ]] || fail "OCI config 파일이 없습니다: $OCI_CONFIG_FILE"

  OCI_REGION="${OCI_REGION:-$(config_value "$OCI_PROFILE" "region")}"
  TENANCY_OCID="${TENANCY_OCID:-$(config_value "$OCI_PROFILE" "tenancy")}"
  COMPARTMENT_OCID="${COMPARTMENT_OCID:-$TENANCY_OCID}"
  RESOURCE_PREFIX="${RESOURCE_PREFIX:-a1}"
  INSTANCE_NAME="${INSTANCE_NAME:-a1-instance}"
  CONTROLLER_INSTANCE_NAME="${CONTROLLER_INSTANCE_NAME:-a1-controller}"
  SSH_PUBLIC_KEY_PATH="${SSH_PUBLIC_KEY_PATH:-$HOME/.ssh/oracle_a1.pub}"
  SSH_PRIVATE_KEY_PATH="${SSH_PRIVATE_KEY_PATH:-${SSH_PUBLIC_KEY_PATH%.pub}}"
  VCN_CIDR="${VCN_CIDR:-10.42.0.0/16}"
  PUBLIC_SUBNET_CIDR="${PUBLIC_SUBNET_CIDR:-10.42.0.0/24}"
  A1_OCPUS="${A1_OCPUS:-4}"
  A1_MEMORY_GBS="${A1_MEMORY_GBS:-24}"
  BOOT_VOLUME_GBS="${BOOT_VOLUME_GBS:-50}"
  CONTROLLER_BOOT_VOLUME_GBS="${CONTROLLER_BOOT_VOLUME_GBS:-50}"
  RETRY_DELAY_SECONDS="${RETRY_DELAY_SECONDS:-120}"
  MAX_RETRY_DELAY_SECONDS="${MAX_RETRY_DELAY_SECONDS:-120}"
  OCI_CONNECTION_TIMEOUT="${OCI_CONNECTION_TIMEOUT:-10}"
  OCI_READ_TIMEOUT="${OCI_READ_TIMEOUT:-120}"

  [[ -r "$SSH_PUBLIC_KEY_PATH" ]] || fail "SSH 공개키를 읽을 수 없습니다: $SSH_PUBLIC_KEY_PATH"

  terraform -chdir="$TERRAFORM_DIR" init -input=false >/dev/null
  terraform -chdir="$TERRAFORM_DIR" apply -input=false -auto-approve \
    -var "oci_profile=$OCI_PROFILE" \
    -var "region=$OCI_REGION" \
    -var "tenancy_ocid=$TENANCY_OCID" \
    -var "compartment_ocid=$COMPARTMENT_OCID" \
    -var "resource_prefix=$RESOURCE_PREFIX" \
    -var "vcn_cidr=$VCN_CIDR" \
    -var "public_subnet_cidr=$PUBLIC_SUBNET_CIDR" \
    -var "ssh_public_key_path=$SSH_PUBLIC_KEY_PATH" \
    -var "ssh_private_key_path=$SSH_PRIVATE_KEY_PATH" \
    -var "controller_instance_name=$CONTROLLER_INSTANCE_NAME" \
    -var "instance_name=$INSTANCE_NAME" \
    -var "controller_boot_volume_gbs=$CONTROLLER_BOOT_VOLUME_GBS" \
    -var "a1_boot_volume_gbs=$BOOT_VOLUME_GBS" \
    -var "a1_ocpus=$A1_OCPUS" \
    -var "a1_memory_gbs=$A1_MEMORY_GBS" \
    -var "retry_delay_seconds=$RETRY_DELAY_SECONDS" \
    -var "max_retry_delay_seconds=$MAX_RETRY_DELAY_SECONDS" \
    -var "oci_connection_timeout=$OCI_CONNECTION_TIMEOUT" \
    -var "oci_read_timeout=$OCI_READ_TIMEOUT"

  local controller_instance_id
  local controller_ip

  controller_instance_id="$(terraform -chdir="$TERRAFORM_DIR" output -raw controller_instance_id)"
  [[ -n "$controller_instance_id" ]] || fail "controller_instance_id output 조회 실패"

  controller_ip="$(wait_for_controller_ip "$controller_instance_id")" || fail "컨트롤러 공인 IP 조회 실패"

  cat <<EOF

Controller Instance ID : $controller_instance_id
Controller Name        : $CONTROLLER_INSTANCE_NAME
Controller Public IP   : $controller_ip
Controller SSH         : ssh -i $SSH_PRIVATE_KEY_PATH ubuntu@$controller_ip
Controller Log         : sudo journalctl -u a1-provisioner.service -f

컨트롤러가 부팅 후 cloud-init과 systemd로 A1 생성 재시도를 시작합니다.
정책 전파와 OCI 용량 상태에 따라 첫 시도까지 몇 분 걸릴 수 있습니다.
EOF
}

main "$@"
