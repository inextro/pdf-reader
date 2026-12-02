# Feature map

How to drive and observe Quillo's AC with the test app. Intended behavior lives in `harness/features/`; each file here
links to the spec it serves. When an AC in the spec is marked `(verify)`, it should appear here.

| File | Spec | Status |
|---|---|---|
| [test-app.md](test-app.md) | `harness/features/app.md` (test app) | driven 2026-12-02 |
| [connector.md](connector.md) | `harness/features/chrome-extension.md`, `library.md` | `journeys/connector-library.sh`, 14/14 on 2026-12-02 |
| [windows.md](windows.md) | `reader.md`, `claude-panel.md`, `library.md` | not driven yet: needs Accessibility permission for Orca Computer Use |

Scripted journeys live in `../journeys/`. Run one after changing the area it covers.
