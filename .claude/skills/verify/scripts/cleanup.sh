#!/usr/bin/env bash
# Quit the test app, remove the bundle and its LaunchServices entry.
# Keeps evidence ($RUN_ROOT/evidence) and leaves the real Quillo alone. Never kills by name.
set -uo pipefail
source "$(dirname "$0")/common.sh"
pid="$(test_pid || true)"
if [ -n "$pid" ]; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do kill -0 "$pid" 2>/dev/null || break; sleep 0.25; done
  if kill -0 "$pid" 2>/dev/null; then kill "$pid"; fi
  echo "stopped Quillo Test (pid $pid)"
fi
rm -f "$PID_FILE"
if [ -d "$APP" ]; then "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true; rm -rf "${APP:?}"; echo "removed $APP"; fi
echo "evidence kept in $EVIDENCE_ROOT"
