#!/usr/bin/env bash
set -euo pipefail

cat >&2 <<'EOF'
이 브랜치는 A1 전용 운영 브랜치입니다.
E2 컨트롤러 bootstrap은 비활성화되어 있습니다.

대신 아래 스크립트를 사용하세요.
- scripts/a1_status.sh
EOF

exit 1
