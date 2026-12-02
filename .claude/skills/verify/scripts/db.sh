#!/usr/bin/env bash
# Read-only query on the TEST library. Usage: db.sh "select id, title from items"
set -euo pipefail
source "$(dirname "$0")/common.sh"
sqlite3 -readonly -header "file:$TEST_DATA/library.sqlite?mode=ro" "$1"
