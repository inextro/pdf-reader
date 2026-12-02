# Windows: library, reader, Claude panel

Spec: `harness/features/library.md`, `reader.md`, `claude-panel.md`. Most of their AC are about what the user sees and clicks.

## Sub-features

- `library` the library window lists items and collections.
- `reader` opening a PDF makes a reader tab.
- `claude` the Claude panel in a reader tab.

## How to get to it (user POV)

- The library window opens at launch. Double-clicking an item with a PDF opens it in a reader tab. The Claude panel opens from the reader.

## Driving it with orca computer

Preconditions: `scripts/doctor.sh` passes, and `"${ORCA_CLI_COMMAND:-orca}" computer get-app-state --app com.inextro.paperlibrary.test --no-screenshot --json` returns a tree (not `permission_denied`).

- Not driven yet. On 2026-12-02 `get-app-state` returned `permission_denied`: Orca Computer Use has no Accessibility permission on this Mac. The owner grants it with `orca computer permissions`; then write the first journey here (open the library window's item, check the reader tab in the tree).

## Gotchas

- The app is hidden, so only element actions work (`click --element-index`, `set-value`, `type-text --element-index`). Coordinate clicks, keys and screenshots are refused. If a journey needs them, ask the owner before showing the window.
- For panel rendering without the app, `pmcheck --claude-preview <folder>` draws the Claude panel to PNG.
