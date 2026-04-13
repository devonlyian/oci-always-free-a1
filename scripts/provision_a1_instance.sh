#!/usr/bin/env bash
set -euo pipefail

cat >&2 <<'EOF'
이 브랜치는 A1 전용 운영 브랜치입니다.
새 A1 생성 재시도 워커는 비활성화되어 있습니다.

현재 떠 있는 A1 상태는 아래 스크립트로 확인하세요.
- scripts/a1_status.sh
EOF

exit 1
