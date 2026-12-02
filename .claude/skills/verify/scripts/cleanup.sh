#!/usr/bin/env bash
# Quit the test app, remove the bundle and its LaunchServices entry. Leaves the real Quillo alone. Never kills by name.
# Usage: cleanup.sh            keep evidence (journeys call this mid-run)
#        cleanup.sh --purge    also delete everything the test left behind: evidence, screenshots taken with
#                              `orca computer` since launch.sh, test workspace and test app data. Use once the
#                              result has been reported (the owner wants nothing kept after a test).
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
if [ "${1:-}" = --purge ]; then
  shots="${TMPDIR:-/tmp}/orca-computer-use"
  if [ -f "$RUN_ROOT/started" ] && [ -d "$shots" ]; then
    n=$(find "$shots" -type f -name '*.png' -newer "$RUN_ROOT/started" | wc -l | tr -d ' ')
    find "$shots" -type f -name '*.png' -newer "$RUN_ROOT/started" -delete
    echo "removed $n orca computer screenshots"
  fi
  rm -rf "${RUN_ROOT:?}"
  rm -rf "${TEST_DATA:?}"
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  echo "removed $RUN_ROOT and test app data"
else
  echo "evidence kept in $EVIDENCE_ROOT"
fi
