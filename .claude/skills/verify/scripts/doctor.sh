#!/usr/bin/env bash
# Read-only: is the running test app the one to drive? Exits non-zero with the reason if not.
set -euo pipefail
source "$(dirname "$0")/common.sh"
ok=1
pid="$(test_pid || true)"
if [ -z "$pid" ]; then echo "FAIL Quillo Test is not running"; exit 1; fi
echo "ok   Quillo Test pid $pid"
if [ -f "$PID_FILE" ] && [ "$(cat "$PID_FILE")" != "$pid" ]; then echo "FAIL pid differs from launch.sh's ($(cat "$PID_FILE")): not ours"; ok=0; fi
owner="$(lsof -nP -iTCP:$PORT -sTCP:LISTEN -t 2>/dev/null | head -1 || true)"
if [ "$owner" = "$pid" ]; then echo "ok   port $PORT owned by Quillo Test"; else echo "FAIL port $PORT owner is '${owner:-nobody}'"; ok=0; fi
if ping="$(curl -fsS -m 2 -H 'X-PaperLibrary: 1' "http://127.0.0.1:$PORT/ping")"; then echo "ok   ping $ping"; else echo "FAIL no answer on $PORT"; ok=0; fi
folder="$(defaults read "$BUNDLE_ID" libraryFolder 2>/dev/null || true)"
case "$folder" in "$RUN_ROOT"/*) echo "ok   workspace $folder";; *) echo "FAIL workspace is '$folder', not under $RUN_ROOT"; ok=0;; esac
if [ -f "$TEST_DATA/library.sqlite" ]; then echo "ok   test library $TEST_DATA/library.sqlite"; else echo "note test library not created yet"; fi
real="$(lsof -nP -iTCP:$REAL_PORT -sTCP:LISTEN -t 2>/dev/null | head -1 || true)"
echo "info real Quillo on $REAL_PORT: ${real:-not running} (never driven)"
[ "$ok" = 1 ]
