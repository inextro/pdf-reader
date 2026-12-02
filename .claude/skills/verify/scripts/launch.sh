#!/usr/bin/env bash
# Build the test app, reset its data, and start it hidden in the background on port 23121.
# Usage: launch.sh [--keep-data]   (default: start from empty test data)
set -euo pipefail
source "$(dirname "$0")/common.sh"
cd "$REPO"

if [ -n "$(test_pid)" ]; then echo "Quillo Test is already running (pid $(test_pid)). Run cleanup.sh first." >&2; exit 1; fi
if lsof -nP -iTCP:$PORT -sTCP:LISTEN >/dev/null 2>&1; then echo "Port $PORT is taken by something else:" >&2; lsof -nP -iTCP:$PORT -sTCP:LISTEN >&2; exit 1; fi

./scripts/build-app.sh --test >/dev/null
echo "built: $APP"

if [ "${1:-}" != --keep-data ]; then
  # Only the test app's own data. Never the real PaperLibrary folder or domain.
  rm -rf "${TEST_DATA:?}"
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  rm -rf "${WORKSPACE:?}"
fi
mkdir -p "$WORKSPACE" "$EVIDENCE_ROOT"
# cleanup.sh --purge deletes `orca computer` screenshots newer than this marker.
[ -f "$RUN_ROOT/started" ] || touch "$RUN_ROOT/started"
# A preset workspace skips the "Choose your workspace folder" sheet.
defaults write "$BUNDLE_ID" libraryFolder "$WORKSPACE"

# -g: do not bring it forward. -j: launch hidden, so no window appears over the owner's work.
open -g -j "$APP"
for _ in $(seq 1 60); do
  if curl -fsS -m 1 -H 'X-PaperLibrary: 1' "http://127.0.0.1:$PORT/ping" >/dev/null 2>&1; then
    test_pid > "$PID_FILE"
    echo "ready: pid $(cat "$PID_FILE"), http://127.0.0.1:$PORT, workspace $WORKSPACE"
    exit 0
  fi
  sleep 0.5
done
echo "Quillo Test did not answer on port $PORT within 30 s" >&2
exit 1
