---
name: verify
description: "Drive Quillo (macOS paper library + PDF reader) through its isolated test app to prove behavior: launch Quillo Test hidden on port 23121, call the connector the way the Chrome extension does, read the test library, drive windows with `orca computer`, and keep evidence. Use after changing app behavior, for AC marked (verify) in harness/features, or when asked to confirm something works in the real app."
---

# Verify Quillo

Quillo is a macOS app (library window, PDF reader tabs, Claude panel) plus a local connector the Chrome extension posts to.
Verification always uses the **test app** `build/Quillo Test.app` (bundle ID `com.inextro.paperlibrary.test`):
its data is `~/Library/Application Support/PaperLibrary-Test`, its settings domain is separate, its connector listens on
**23121**, and it does not register `paperlibrary://` or PDF opening. The real Quillo (port 23120, `PaperLibrary/`)
may be running the whole time and is never driven, written, quit, or restarted.

What should happen is in `harness/features/*.md` (AC lines). The files in [features/](features/README.md) only say how to
drive and observe them. If they disagree with the spec, the spec wins and the map is drift.

Hard rules:
- Never send requests to 23120 or write to `~/Library/Application Support/PaperLibrary/`. Use `scripts/api.sh` and `scripts/db.sh`, which only reach the test app.
- Never bring a window forward or take the owner's keyboard or pointer. The app is launched hidden (`open -g -j`). `orca computer` actions run in the background; never pass `--restore-window` or `--activate` without asking the owner.
- Real `claude` calls cost the owner's quota. Prefer `pmcheck --claude-preview` / `--claude-context`; ask before a journey that sends a real message.

## Launch

```sh
.claude/skills/verify/scripts/launch.sh            # build test app, wipe test data, start hidden, wait for 23121
.claude/skills/verify/scripts/launch.sh --keep-data # same, but keep the previous test library and workspace
```

Ready means `/ping` on 23121 answers; the script waits up to 30 s and prints the pid and workspace.
It presets the workspace to `$TMPDIR/quillo-verify/workspace`, so the "Choose your workspace folder" sheet never appears.
It refuses to start if a test app is already running or 23121 is taken. A fresh start has an empty library and no collections.

## Doctor

```sh
.claude/skills/verify/scripts/doctor.sh
```

Read-only. Checks: the test app process is the one `launch.sh` started, it owns port 23121, `/ping` answers, its workspace is
under `$TMPDIR/quillo-verify`, and the test library exists. It also prints whether the real Quillo is on 23120 (information only).
Run it before the first drive, after any failed drive, and whenever something looks off.

## Drive

**Connector (what the Chrome extension does)**: `scripts/api.sh METHOD PATH [JSON]`, which adds `X-PaperLibrary: 1`.
Endpoints: `GET /ping`, `GET /collections`, `POST /save`, `POST /attach`, `POST /attach-file`, `POST /collection`, `POST /reference`.
Shapes are in `Sources/PaperLibrary/Connector.swift`; worked calls are in [features/connector.md](features/connector.md).

**Library state**: `scripts/db.sh "<select …>"` opens the test `library.sqlite` read-only. Workspace folders are files under
`$TMPDIR/quillo-verify/workspace` (each subfolder is a collection; the app syncs within a second or two).

**Windows** (library, reader tabs, Claude panel): `orca computer` with `--app com.inextro.paperlibrary.test`.
Load its guide first with `"${ORCA_CLI_COMMAND:-orca}" skills get computer-use`. Element actions work on the hidden app;
coordinate clicks, keys and screenshots of a hidden window do not. Needs Accessibility permission for Orca Computer Use;
if `get-app-state` returns `permission_denied`, stop and tell the owner (`orca computer permissions`). See [features/windows.md](features/windows.md).

**Non-UI logic**: `./scripts/check.sh` (pmcheck). Use it instead of the app when the AC is about data, not the UI.

## Evidence

```sh
E=$(.claude/skills/verify/scripts/evidence.sh <ac-or-feature>)   # $TMPDIR/quillo-verify/evidence/<time>-<name>/
```

Save into `$E`: each request and its response (`… | tee $E/<step>.json`), `db.sh` output before and after, `doctor.sh` output,
and for windows the `orca computer --json` tree text and screenshot path. Proof standards:
- Exercise the real user path (the connector the extension uses, menus and buttons a user clicks), not internal setters.
- Capture the action and the resulting state, and check side effects (rows in the test library, folders and PDFs in the workspace) as well as responses.
- A journey that cannot run reports a failure with the reason. Never weaken it to pass.

Evidence stays outside the repo and survives plain cleanup (journeys restart the app mid-run). `--purge` removes it.

## Cleanup

```sh
.claude/skills/verify/scripts/cleanup.sh
```

Quits the test app by bundle ID (never by name, so the real Quillo is safe), removes `build/Quillo Test.app` and its
LaunchServices entry, and keeps `$TMPDIR/quillo-verify/evidence`. Test data stays until the next `launch.sh` wipes it.
Run it after every run, including failed ones.

When the session's testing is done and the result is reported, run `cleanup.sh --purge`: the owner wants nothing
left behind. It also deletes the evidence folder, the screenshots `orca computer` saved since `launch.sh`, the test
workspace and the test app's data. Put anything the owner should keep (a screenshot to show) in the report first.

## Journeys

`journeys/<area>.sh` runs a whole area end to end (launch, checks, cleanup) and exits non-zero on any FAIL.
- `journeys/connector-library.sh`: Chrome extension save path and workspace library rules.

## Helpers

All in `scripts/`, executable, sourced settings in `common.sh` (paths, ports, bundle ID):
`launch.sh`, `doctor.sh`, `api.sh`, `db.sh`, `evidence.sh`, `cleanup.sh`, `sample-pdf.py <out.pdf> "<title>"`.
