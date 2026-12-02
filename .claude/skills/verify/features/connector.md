# Connector (Chrome extension path)

Spec: `harness/features/chrome-extension.md` (save, Move here, Add as reference) and `harness/features/library.md`
(collections are workspace folders). The extension posts page metadata to the app; these calls do the same against 23121.

## Sub-features

- `save` a web page with citation meta tags becomes a library item.
- `collection` an item moves into a collection (`Move here`).
- `reference` an existing item is added to another collection as a reference.
- `attach` a PDF is attached to an existing item.

## How to get to it (user POV)

- On a paper page, click the Save to Quillo extension; the popup offers a collection, and for an existing paper, Move here or Add as reference.

## Driving it with verify scripts

The whole journey is scripted: `journeys/connector-library.sh` (launch, 14 checks, relaunch, cleanup; prints PASS/FAIL, writes `results.txt` into the evidence folder). The steps below are the manual version.

Preconditions: `scripts/doctor.sh` passes. Fresh launch: no items, no collections.

- **Save.** `scripts/api.sh POST /save '{"url":"https://example.org/verify-paper","title":"Verify Paper","meta":[["citation_title","A Verification Paper for Quillo"],["citation_author","Doe, Jane"],["citation_publication_date","2024"]]}'`.
  Response has `"id":1`, `"existing":false`, `"citationKey":"doe2024verification"`. `scripts/db.sh "select id,type,title,year from items"` shows one `journalArticle` row.
- **Make a collection.** `mkdir "$TMPDIR/quillo-verify/workspace/Verify"`, then poll `scripts/api.sh GET /collections` until it lists `Verify` (about 1 s).
- **Move.** `scripts/api.sh POST /collection '{"id":1,"to":<Verify id>}'` returns `{"ok":true}`; `scripts/db.sh "select c.name, ci.item_id from collection_items ci join collections c on c.id=ci.collection_id"` shows `Verify|1`.
- **Proof.** tee every response and db query into the evidence folder.

## Gotchas

- The saved title is normalized (`A verification paper for quillo`). Assert on the response and DB, not on the input string.
- `save` runs metadata lookup; with only meta tags and an example.org URL it returns at once. A real DOI or arXiv URL makes network calls and can take seconds.
- `attach` takes the raw PDF bytes (`Content-Type: application/pdf`, `?id=`), as background.js sends them; `scripts/sample-pdf.py` makes a one-page PDF.
- Without an `archive` folder in the workspace, a new PDF lands in the workspace root.
- The extension folder in App Support is created by Install Chrome Extension…, not at launch; launch only refreshes an existing copy.
- `allowReferences` is read on each request, so `defaults write com.inextro.paperlibrary.test allowReferences -bool false` takes effect without relaunch.
