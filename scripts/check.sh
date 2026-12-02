#!/usr/bin/env bash
# 커밋 전 점검: 빌드, pmcheck(UI 없는 타깃 검사), 크롬 확장 테스트. 실제 서재와 실제 claude는 건드리지 않는다.
# 확인용이라 arm64 debug로만 빌드한다. 하나라도 실패하면 0이 아닌 값으로 끝난다.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== swift build (debug, arm64)"
swift build -c debug --arch arm64

echo "== pmcheck"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/quillo-pmcheck.XXXXXX")"
"$(swift build -c debug --arch arm64 --show-bin-path)/pmcheck" "$OUT" | tail -5

echo "== Chrome extension tests"
if command -v node >/dev/null 2>&1; then
  node --test Extension/tests
else
  echo "node가 없어 건너뜀"
fi

echo "== OK"
