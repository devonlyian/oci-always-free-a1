#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT_DIR/.env"
OCI_CONFIG_FILE="${OCI_CONFIG_FILE:-$HOME/.oci/config}"

usage() {
  cat <<'EOF'
사용법: scripts/a1_status.sh [--help]

기존 A1 인스턴스 상태를 조회하고 공인 IP와 SSH 접속 명령을 출력합니다.
EOF
}

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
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

instance_id() {
  oci_cmd compute instance list \
    --compartment-id "$COMPARTMENT_OCID" \
    --display-name "$INSTANCE_NAME" \
    --all | jq -r '
      .data[]
      | select(."lifecycle-state" != "TERMINATED" and ."lifecycle-state" != "TERMINATING")
      | .id
    ' | head -n 1
}

main() {
  if [[ "${1:-}" == "--help" ]]; then
    usage
    exit 0
  fi

  load_env

  command -v oci >/dev/null 2>&1 || fail "oci 명령이 없습니다."
  command -v jq >/dev/null 2>&1 || fail "jq 명령이 없습니다."
  [[ -f "$OCI_CONFIG_FILE" ]] || fail "OCI config 파일이 없습니다: $OCI_CONFIG_FILE"

  OCI_PROFILE="${OCI_PROFILE:-DEFAULT}"
  OCI_REGION="${OCI_REGION:-$(config_value "$OCI_PROFILE" "region")}"
  TENANCY_OCID="${TENANCY_OCID:-$(config_value "$OCI_PROFILE" "tenancy")}"
  COMPARTMENT_OCID="${COMPARTMENT_OCID:-$TENANCY_OCID}"
  INSTANCE_NAME="${INSTANCE_NAME:-a1-instance}"
  SSH_PRIVATE_KEY_PATH="${SSH_PRIVATE_KEY_PATH:-$HOME/.ssh/oracle_a1}"

  [[ -n "${OCI_REGION:-}" ]] || fail "OCI region 값을 찾지 못했습니다."
  [[ -n "${TENANCY_OCID:-}" ]] || fail "tenancy 값을 찾지 못했습니다."

  local target_id
  local details_json
  local public_ip

  target_id="$(instance_id)"
  [[ -n "$target_id" ]] || fail "활성 상태의 A1 인스턴스를 찾지 못했습니다: $INSTANCE_NAME"

  details_json="$(oci_cmd compute instance get --instance-id "$target_id")"
  public_ip="$(
    oci_cmd compute instance list-vnics \
      --compartment-id "$COMPARTMENT_OCID" \
      --instance-id "$target_id" \
      --all | jq -r '.data[0]."public-ip" // empty'
  )"

  jq -r --arg public_ip "$public_ip" --arg ssh_key "$SSH_PRIVATE_KEY_PATH" '
    .data
    | [
        "Name        : " + ."display-name",
        "Instance ID : " + .id,
        "State       : " + ."lifecycle-state",
        "Shape       : " + .shape,
        "OCPUs       : " + (."shape-config".ocpus | tostring),
        "Memory GB   : " + (."shape-config"."memory-in-gbs" | tostring),
        "Region      : " + .region,
        "AD          : " + ."availability-domain",
        "Public IP   : " + (if $public_ip == "" then "-" else $public_ip end),
        "SSH         : " + (if $public_ip == "" then "공인 IP 없음" else "ssh -i " + $ssh_key + " ubuntu@" + $public_ip end)
      ]
    | .[]
  ' <<<"$details_json"
}

main "$@"
