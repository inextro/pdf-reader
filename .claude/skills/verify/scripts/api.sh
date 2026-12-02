#!/usr/bin/env bash
# Call the test app's connector (always port 23121, never the real 23120).
# Usage: api.sh GET /ping | api.sh POST /save '<json>'
set -euo pipefail
source "$(dirname "$0")/common.sh"
method="$1"; path="$2"; body="${3:-}"
if [ "$method" = GET ]; then
  curl -sS -m 60 -H 'X-PaperLibrary: 1' "http://127.0.0.1:$PORT$path"
else
  curl -sS -m 60 -X "$method" -H 'X-PaperLibrary: 1' -H 'Content-Type: application/json' --data "$body" "http://127.0.0.1:$PORT$path"
fi
echo
