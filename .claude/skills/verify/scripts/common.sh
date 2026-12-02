# Shared settings for the verify scripts. Source it; do not run it.
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
APP="$REPO/build/Quillo Test.app"
BUNDLE_ID="com.inextro.paperlibrary.test"
PORT=23121
REAL_PORT=23120
RUN_ROOT="${TMPDIR:-/tmp}/quillo-verify"
WORKSPACE="$RUN_ROOT/workspace"
EVIDENCE_ROOT="$RUN_ROOT/evidence"
PID_FILE="$RUN_ROOT/app.pid"
TEST_DATA="$HOME/Library/Application Support/PaperLibrary-Test"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
test_pid() { pgrep -f "Quillo Test.app/Contents/MacOS/Quillo" | head -1; }
