#!/usr/bin/env bash
# Journey: Chrome extension save path + workspace library rules, against the test app only.
# Covers harness/features/chrome-extension.md and library.md items marked (verify).
# Usage: journeys/connector-library.sh   (launches, drives, relaunches, cleans up; prints PASS/FAIL per check)
set -uo pipefail
V="$(cd "$(dirname "$0")/.." && pwd)"; S="$V/scripts"
source "$S/common.sh"
E="$("$S/evidence.sh" connector-library)"
pass=0; fail=0
check() { if [ "$1" = 0 ]; then echo "PASS $2"; pass=$((pass+1)); else echo "FAIL $2"; fail=$((fail+1)); fi; echo "$( [ "$1" = 0 ] && echo PASS || echo FAIL ) $2" >> "$E/results.txt"; }
api() { "$S/api.sh" "$@"; }
db() { "$S/db.sh" "$1" | tail -n +2; }
wait_for() { for _ in $(seq 1 20); do eval "$1" >/dev/null 2>&1 && return 0; sleep 0.5; done; return 1; }
col_id() { api GET /collections | python3 -c "import json,sys; print(next((c['id'] for c in json.load(sys.stdin)['collections'] if c['name']=='$1'), ''))"; }

"$S/launch.sh" > "$E/launch.txt" 2>&1 || { cat "$E/launch.txt"; exit 1; }
"$S/doctor.sh" > "$E/doctor.txt" || { cat "$E/doctor.txt"; "$S/cleanup.sh"; exit 1; }

# Collections are folders
mkdir -p "$WORKSPACE/Alpha" "$WORKSPACE/Beta"
wait_for '[ -n "$(col_id Alpha)" ] && [ -n "$(col_id Beta)" ]'
check $? "LIB-1 workspace의 새 폴더가 컬렉션이 된다"
A=$(col_id Alpha); B=$(col_id Beta)

# Save a page, then attach its PDF the way background.js does
api POST /save '{"url":"https://example.org/verify-paper","title":"Verify Paper","meta":[["citation_title","A Verification Paper for Quillo"],["citation_author","Doe, Jane"],["citation_publication_date","2024"]]}' > "$E/save.json"
ID=$(python3 -c "import json; print(json.load(open('$E/save.json'))['id'])")
python3 "$S/sample-pdf.py" "$E/sample.pdf" "A Verification Paper for Quillo"
curl -sS -m 60 -X POST -H 'X-PaperLibrary: 1' -H 'Content-Type: application/pdf' --data-binary @"$E/sample.pdf" \
  "http://127.0.0.1:$PORT/attach?id=$ID" > "$E/attach.json"
REL=$(db "select path from attachments where item_id=$ID")
echo "$REL" > "$E/attachment-path.txt"
[ -n "$REL" ] && [ -f "$WORKSPACE/$REL" ]
check $? "CE-2 저장한 논문에 PDF가 붙고 workspace 안에 파일이 생긴다 ($REL)"
case "$REL" in /*) false;; *) true;; esac
check $? "LIB-2 PDF 경로는 workspace 기준 상대 경로다"

# Move here: the original moves with its PDF
api POST /collection "{\"id\":$ID,\"from\":null,\"to\":$A}" > "$E/move.json"
wait_for '[ "$(db "select path from attachments where item_id=$ID")" != "$REL" ]'
NEW=$(db "select path from attachments where item_id=$ID"); echo "$NEW" >> "$E/attachment-path.txt"
[ -f "$WORKSPACE/$NEW" ] && [ "$(dirname "$NEW")" = Alpha ] && [ ! -f "$WORKSPACE/$REL" ]
check $? "LIB-3 원본 논문을 컬렉션으로 옮기면 PDF도 그 폴더로 옮겨진다 ($NEW)"

# Add as reference: collection row, no file
api POST /reference "{\"id\":$ID,\"to\":$B}" > "$E/reference.json"
grep -q 'Added to “Beta” (reference).' "$E/reference.json" && \
  [ "$(db "select count(*) from collection_items where item_id=$ID and collection_id=$B")" = 1 ] && \
  [ -z "$(ls -A "$WORKSPACE/Beta")" ]
check $? "LIB-4 참조로 넣으면 컬렉션에 들어가지만 파일은 생기지 않는다, 문구 'Added to “Beta” (reference).'"

api POST /reference "{\"id\":$ID,\"to\":$B}" > "$E/reference-again.json"
grep -q '"added":false' "$E/reference-again.json"
check $? "CE-3 이미 그 컬렉션에 있으면 참조를 다시 넣지 않는다"

# Saving the same page again reports an existing paper (the popup's duplicate path)
api POST /save '{"url":"https://example.org/verify-paper","title":"Verify Paper","meta":[["citation_title","A Verification Paper for Quillo"],["citation_author","Doe, Jane"],["citation_publication_date","2024"]]}' > "$E/save-again.json"
grep -q '"existing":true' "$E/save-again.json"
check $? "CE-4 이미 있는 논문을 다시 저장하면 existing으로 알려 팝업이 Move here·Add as reference를 보인다"

# Finder rename while running
mv "$WORKSPACE/Alpha" "$WORKSPACE/Alpha2"
wait_for '[ -n "$(col_id Alpha2)" ] && [ "$(db "select path from attachments where item_id=$ID" | cut -d/ -f1)" = Alpha2 ]'
check $? "LIB-5 Finder에서 컬렉션 폴더 이름을 바꾸면 컬렉션과 PDF 경로가 따라간다"
[ "$(col_id Alpha2)" = "$A" ]
check $? "LIB-5b 이름이 바뀐 폴더는 같은 컬렉션으로 따라간다(새 컬렉션이 아님)"

# Backup in the workspace
wait_for '[ -f "$WORKSPACE/.Quillo/Quillo.json" ] && grep -q "A verification paper" "$WORKSPACE/.Quillo/Quillo.json"'
check $? "LIB-6 workspace/.Quillo/Quillo.json에 최신 백업이 생긴다"
ls -la "$WORKSPACE/.Quillo" > "$E/backup-ls.txt" 2>&1

# Changes while the app is off are applied at the next launch
"$S/cleanup.sh" > "$E/cleanup-1.txt" 2>&1
mkdir -p "$WORKSPACE/Gamma"
# Simulate an extension installed by an older app version
cp -R "$REPO/Extension/Chrome" "$TEST_DATA/ChromeExtension"
echo "// old" >> "$TEST_DATA/ChromeExtension/background.js"
# Allow references off for the relaunch (test domain only)
"$S/launch.sh" --keep-data > "$E/relaunch.txt" 2>&1 || { cat "$E/relaunch.txt"; exit 1; }
defaults write "$BUNDLE_ID" allowReferences -bool false
wait_for '[ -n "$(col_id Gamma)" ]'
check $? "LIB-7 앱이 꺼져 있을 때 만든 폴더는 켤 때 컬렉션이 된다"
diff -r "$APP/Contents/Resources/ChromeExtension" "$TEST_DATA/ChromeExtension" > "$E/ce1-diff.txt" 2>&1
check $? "CE-1 설치된 확장이 앱 안의 것과 다르면 켤 때 새 파일로 바꾼다"
G=$(col_id Gamma)
api POST /reference "{\"id\":$ID,\"to\":$G}" > "$E/reference-off.json"
[ "$(db "select count(*) from collection_items where item_id=$ID and collection_id=$G")" = 0 ]
check $? "CE-5 Allow references가 꺼져 있으면 참조를 넣지 않는다"
grep -q 'Turn on Allow references in Settings.' "$E/reference-off.json"
check $? "CE-5b 그때 문구는 'Turn on Allow references in Settings.'"

db "select i.id, i.title, a.path from items i left join attachments a on a.item_id=i.id" > "$E/items-final.txt"
db "select c.name, ci.item_id from collection_items ci join collections c on c.id=ci.collection_id" > "$E/collection-items-final.txt"
"$S/cleanup.sh" > "$E/cleanup-2.txt" 2>&1
echo "== $pass passed, $fail failed. Evidence: $E"
[ "$fail" = 0 ]
