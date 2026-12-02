# Project skills

`create-verification-skill`, `maintain-verification-skill`, and `tdd` come from
[pstack-claude](https://github.com/michael-denyer/pstack-claude) (commit `3089f16`), a Claude Code port of
Lauren Tan's pstack, under the MIT license (`PSTACK-LICENSE`). Only these three were taken. The plugin itself, its
SessionStart routing hook, and `poteto-mode` are not installed.

Local changes: removed the links to `poteto-mode` platform mappings (Codex, Copilot, Muse, Antigravity), and added an
"In Quillo" note at the top of each skill (test app only, no focus stealing, `harness/features` as the feature
source, no PRs).

`verify/` is generated for this repo by `/create-verification-skill`.
