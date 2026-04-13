#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

assert_contains() {
  local haystack="$1"
  local needle="$2"

  if [[ "$haystack" != *"$needle"* ]]; then
    printf 'expected output to contain: %s\n' "$needle" >&2
    printf 'actual output:\n%s\n' "$haystack" >&2
    return 1
  fi
}

run_expect_failure() {
  local output=""

  set +e
  output="$("$@" 2>&1)"
  local status=$?
  set -e

  if [[ $status -eq 0 ]]; then
    printf 'command unexpectedly succeeded: %s\n' "$*" >&2
    printf 'output:\n%s\n' "$output" >&2
    return 1
  fi

  printf '%s' "$output"
}

main() {
  local bootstrap_output
  local provision_output
  local help_output

  bootstrap_output="$(run_expect_failure bash "$ROOT_DIR/scripts/bootstrap_controller.sh")"
  assert_contains "$bootstrap_output" "A1 전용 운영 브랜치"

  provision_output="$(run_expect_failure bash "$ROOT_DIR/scripts/provision_a1_instance.sh")"
  assert_contains "$provision_output" "A1 전용 운영 브랜치"

  help_output="$(bash "$ROOT_DIR/scripts/a1_status.sh" --help)"
  assert_contains "$help_output" "기존 A1 인스턴스 상태를 조회"
}

main "$@"
