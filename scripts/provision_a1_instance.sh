#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TERRAFORM_DIR="$ROOT_DIR/terraform"
ENV_FILE="$ROOT_DIR/.env"
OCI_CONFIG_FILE="${OCI_CONFIG_FILE:-$HOME/.oci/config}"
AVAILABILITY_DOMAINS=()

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

oci_cmd() {
  local -a cmd
  cmd=(
    oci
    --region "$OCI_REGION"
    --connection-timeout "$OCI_CONNECTION_TIMEOUT"
    --read-timeout "$OCI_READ_TIMEOUT"
  )

  if [[ "$OCI_AUTH_MODE" == "instance_principal" ]]; then
    cmd+=(--auth instance_principal)
  else
    cmd+=(--profile "$OCI_PROFILE")
  fi

  "${cmd[@]}" "$@"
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

ensure_prereqs() {
  OCI_AUTH_MODE="${OCI_AUTH_MODE:-api_key}"
  SKIP_TERRAFORM="${SKIP_TERRAFORM:-0}"

  require_cmd oci
  require_cmd jq

  if [[ "$SKIP_TERRAFORM" != "1" ]]; then
    require_cmd terraform
  fi

  if [[ "$OCI_AUTH_MODE" != "instance_principal" ]]; then
    [[ -f "$OCI_CONFIG_FILE" ]] || fail "OCI config 파일이 없습니다: $OCI_CONFIG_FILE"
  fi
}

load_config() {
  if [[ "$OCI_AUTH_MODE" == "instance_principal" ]]; then
    OCI_PROFILE="${OCI_PROFILE:-INSTANCE_PRINCIPAL}"
  else
    OCI_PROFILE="${OCI_PROFILE:-DEFAULT}"
    OCI_REGION="${OCI_REGION:-$(config_value "$OCI_PROFILE" "region")}"
    TENANCY_OCID="${TENANCY_OCID:-$(config_value "$OCI_PROFILE" "tenancy")}"
    USER_OCID="$(config_value "$OCI_PROFILE" "user")"
    FINGERPRINT="$(config_value "$OCI_PROFILE" "fingerprint")"

    [[ -n "${USER_OCID:-}" ]] || fail "user 값을 찾지 못했습니다."
    [[ -n "${FINGERPRINT:-}" ]] || fail "fingerprint 값을 찾지 못했습니다."
  fi

  [[ -n "${OCI_REGION:-}" ]] || fail "OCI region 값을 찾지 못했습니다."
  [[ -n "${TENANCY_OCID:-}" ]] || fail "tenancy 값을 찾지 못했습니다."

  COMPARTMENT_OCID="${COMPARTMENT_OCID:-$TENANCY_OCID}"
  RESOURCE_PREFIX="${RESOURCE_PREFIX:-a1}"
  INSTANCE_NAME="${INSTANCE_NAME:-a1-instance}"
  AVAILABILITY_DOMAIN="${AVAILABILITY_DOMAIN:-}"
  IMAGE_OCID="${IMAGE_OCID:-}"
  IMAGE_NAME="${IMAGE_NAME:-}"
  PUBLIC_SUBNET_ID="${PUBLIC_SUBNET_ID:-}"
  VCN_CIDR="${VCN_CIDR:-10.42.0.0/16}"
  PUBLIC_SUBNET_CIDR="${PUBLIC_SUBNET_CIDR:-10.42.0.0/24}"
  SSH_PUBLIC_KEY_PATH="${SSH_PUBLIC_KEY_PATH:-$HOME/.ssh/oracle_a1.pub}"
  SSH_PRIVATE_KEY_PATH="${SSH_PRIVATE_KEY_PATH:-${SSH_PUBLIC_KEY_PATH%.pub}}"
  A1_OCPUS="${A1_OCPUS:-4}"
  A1_MEMORY_GBS="${A1_MEMORY_GBS:-24}"
  BOOT_VOLUME_GBS="${BOOT_VOLUME_GBS:-50}"
  RETRY_DELAY_SECONDS="${RETRY_DELAY_SECONDS:-120}"
  MAX_RETRY_DELAY_SECONDS="${MAX_RETRY_DELAY_SECONDS:-120}"
  OCI_CONNECTION_TIMEOUT="${OCI_CONNECTION_TIMEOUT:-10}"
  OCI_READ_TIMEOUT="${OCI_READ_TIMEOUT:-120}"

  [[ -r "$SSH_PUBLIC_KEY_PATH" ]] || fail "SSH 공개키를 읽을 수 없습니다: $SSH_PUBLIC_KEY_PATH"
}

discover_availability_domains() {
  local -a discovered_domains

  if [[ -n "$AVAILABILITY_DOMAIN" ]]; then
    AVAILABILITY_DOMAINS=("$AVAILABILITY_DOMAIN")
    return 0
  fi

  mapfile -t discovered_domains < <(
    oci_cmd iam availability-domain list \
      --compartment-id "$TENANCY_OCID" \
      --all | jq -r '.data[].name'
  )

  [[ "${#discovered_domains[@]}" -gt 0 ]] || fail "Availability Domain 조회 실패"

  AVAILABILITY_DOMAINS=("${discovered_domains[@]}")
  AVAILABILITY_DOMAIN="${AVAILABILITY_DOMAINS[0]}"
}

discover_image() {
  local image_json

  if [[ -n "$IMAGE_OCID" ]]; then
    IMAGE_NAME="${IMAGE_NAME:-$IMAGE_OCID}"
    return 0
  fi

  image_json="$(
    oci_cmd compute image list \
      --compartment-id "$TENANCY_OCID" \
      --operating-system "Canonical Ubuntu" \
      --operating-system-version "24.04 Minimal aarch64" \
      --shape "VM.Standard.A1.Flex" \
      --all | jq -r '.data | sort_by(."time-created") | last'
  )"

  IMAGE_OCID="$(jq -r '.id' <<<"$image_json")"
  IMAGE_NAME="$(jq -r '."display-name"' <<<"$image_json")"

  [[ -n "${IMAGE_OCID:-}" && "$IMAGE_OCID" != "null" ]] || fail "Ubuntu 24.04 Minimal aarch64 이미지 조회 실패"
}

ensure_network() {
  if [[ "$SKIP_TERRAFORM" == "1" ]]; then
    [[ -n "${PUBLIC_SUBNET_ID:-}" ]] || fail "SKIP_TERRAFORM=1 이면 PUBLIC_SUBNET_ID가 필요합니다."
    return 0
  fi

  terraform -chdir="$TERRAFORM_DIR" init -input=false >/dev/null

  terraform -chdir="$TERRAFORM_DIR" apply -input=false -auto-approve \
    -var "oci_profile=$OCI_PROFILE" \
    -var "region=$OCI_REGION" \
    -var "compartment_ocid=$COMPARTMENT_OCID" \
    -var "tenancy_ocid=$TENANCY_OCID" \
    -var "resource_prefix=$RESOURCE_PREFIX" \
    -var "vcn_cidr=$VCN_CIDR" \
    -var "public_subnet_cidr=$PUBLIC_SUBNET_CIDR" \
    -var "ssh_public_key_path=$SSH_PUBLIC_KEY_PATH" \
    -var "instance_name=$INSTANCE_NAME" \
    -var "a1_ocpus=$A1_OCPUS" \
    -var "a1_memory_gbs=$A1_MEMORY_GBS" \
    -var "a1_boot_volume_gbs=$BOOT_VOLUME_GBS" \
    -var "retry_delay_seconds=$RETRY_DELAY_SECONDS" \
    -var "max_retry_delay_seconds=$MAX_RETRY_DELAY_SECONDS" \
    -var "oci_connection_timeout=$OCI_CONNECTION_TIMEOUT" \
    -var "oci_read_timeout=$OCI_READ_TIMEOUT" >/dev/null

  PUBLIC_SUBNET_ID="$(terraform -chdir="$TERRAFORM_DIR" output -raw public_subnet_id)"
  [[ -n "${PUBLIC_SUBNET_ID:-}" ]] || fail "Terraform output public_subnet_id 조회 실패"
}

existing_instance_id() {
  oci_cmd compute instance list \
    --compartment-id "$COMPARTMENT_OCID" \
    --display-name "$INSTANCE_NAME" \
    --all | jq -r '
      .data[]
      | select(."lifecycle-state" != "TERMINATED" and ."lifecycle-state" != "TERMINATING")
      | .id
    ' | head -n 1
}

instance_availability_domain() {
  local instance_id="$1"

  oci_cmd compute instance get \
    --instance-id "$instance_id" | jq -r '.data."availability-domain" // empty'
}

wait_for_public_ip() {
  local instance_id="$1"
  local availability_domain="$2"
  local vnic_id=""
  local public_ip=""
  local attempt=1

  while [[ $attempt -le 30 ]]; do
    vnic_id="$(
      oci_cmd compute instance list-vnics \
        --compartment-id "$COMPARTMENT_OCID" \
        --availability-domain "$availability_domain" \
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

launch_instance_once() {
  local availability_domain="$1"
  local out_file err_file status
  out_file="$(mktemp)"
  err_file="$(mktemp)"

  set +e
  oci_cmd compute instance launch \
    --compartment-id "$COMPARTMENT_OCID" \
    --availability-domain "$availability_domain" \
    --display-name "$INSTANCE_NAME" \
    --shape "VM.Standard.A1.Flex" \
    --shape-config "{\"ocpus\":${A1_OCPUS},\"memoryInGBs\":${A1_MEMORY_GBS}}" \
    --subnet-id "$PUBLIC_SUBNET_ID" \
    --assign-public-ip true \
    --image-id "$IMAGE_OCID" \
    --boot-volume-size-in-gbs "$BOOT_VOLUME_GBS" \
    --ssh-authorized-keys-file "$SSH_PUBLIC_KEY_PATH" \
    >"$out_file" 2>"$err_file"
  status=$?
  set -e

  LAUNCH_STDOUT="$(cat "$out_file")"
  LAUNCH_STDERR="$(cat "$err_file")"
  rm -f "$out_file" "$err_file"

  return "$status"
}

should_retry() {
  local text="$1"

  if grep -Eqi 'Out of host capacity|TooManyRequests|LimitExceeded|InternalError|IncorrectState|Conflict|ServiceError|RequestException|timed out|timeout' <<<"$text"; then
    return 0
  fi

  if [[ "$OCI_AUTH_MODE" == "instance_principal" ]] && grep -Eqi 'NotAuthenticated|NotAuthorizedOrNotFound|401|404' <<<"$text"; then
    return 0
  fi

  return 1
}

create_or_reuse_instance() {
  local instance_id public_ip retry_delay
  local current_ad existing_ad
  local attempt_index=0

  instance_id="$(existing_instance_id || true)"
  if [[ -n "$instance_id" ]]; then
    existing_ad="$(instance_availability_domain "$instance_id")"
    [[ -n "$existing_ad" ]] || fail "기존 인스턴스의 Availability Domain 조회에 실패했습니다: $instance_id"

    log "기존 인스턴스를 재사용합니다: $instance_id ad=$existing_ad"
    if public_ip="$(wait_for_public_ip "$instance_id" "$existing_ad")"; then
      AVAILABILITY_DOMAIN="$existing_ad"
      print_summary "$instance_id" "$public_ip"
      return 0
    fi

    fail "기존 인스턴스의 공인 IP 조회에 실패했습니다: $instance_id"
  fi

  retry_delay="$RETRY_DELAY_SECONDS"

  while true; do
    current_ad="${AVAILABILITY_DOMAINS[$((attempt_index % ${#AVAILABILITY_DOMAINS[@]}))]}"
    AVAILABILITY_DOMAIN="$current_ad"
    log "A1 인스턴스 생성 시도: image=$IMAGE_NAME ad=$current_ad shape=VM.Standard.A1.Flex ocpus=$A1_OCPUS memory=${A1_MEMORY_GBS}GB"

    if launch_instance_once "$current_ad"; then
      instance_id="$(jq -r '.data.id' <<<"$LAUNCH_STDOUT")"
      [[ -n "$instance_id" && "$instance_id" != "null" ]] || fail "생성은 성공했지만 instance id를 파싱하지 못했습니다."

      log "인스턴스 생성 성공: $instance_id"
      if public_ip="$(wait_for_public_ip "$instance_id" "$current_ad")"; then
        print_summary "$instance_id" "$public_ip"
        return 0
      fi

      fail "인스턴스 생성 후 공인 IP 조회에 실패했습니다: $instance_id"
    fi

    if should_retry "$LAUNCH_STDERR"; then
      log "생성 실패. ${retry_delay}초 후 재시도합니다."
      log "$LAUNCH_STDERR"
      attempt_index=$((attempt_index + 1))
      sleep "$retry_delay"
      continue
    fi

    fail "$(printf '재시도 대상이 아닌 오류입니다. 아래 메시지를 확인하세요.\n%s' "$LAUNCH_STDERR")"
  done
}

print_summary() {
  local instance_id="$1"
  local public_ip="$2"

  cat <<EOF

Instance ID : $instance_id
Region      : $OCI_REGION
AD          : $AVAILABILITY_DOMAIN
Image       : $IMAGE_NAME
Public IP   : $public_ip
SSH         : ssh -i $SSH_PRIVATE_KEY_PATH ubuntu@$public_ip
EOF
}

main() {
  load_env
  ensure_prereqs
  load_config
  log "런처 시작: auth=$OCI_AUTH_MODE profile=$OCI_PROFILE region=$OCI_REGION instance=$INSTANCE_NAME"
  discover_availability_domains
  log "탐색된 Availability Domains: ${AVAILABILITY_DOMAINS[*]}"
  discover_image
  ensure_network
  create_or_reuse_instance
}

main "$@"
