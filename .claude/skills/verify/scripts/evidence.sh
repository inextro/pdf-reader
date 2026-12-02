#!/usr/bin/env bash
# Create and print the evidence folder for one run: evidence.sh <feature-or-ac-name>
set -euo pipefail
source "$(dirname "$0")/common.sh"
dir="$EVIDENCE_ROOT/$(date +%Y%m%d-%H%M%S)-$1"
mkdir -p "$dir"; echo "$dir"
