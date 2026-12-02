# Test app isolation

Spec: `harness/features/app.md`, the Quillo Test items. The test app runs beside the real Quillo without touching it.

## Sub-features

- `port` the test app listens on 23121 while the real Quillo keeps 23120.
- `data` the test app uses `PaperLibrary-Test` and its own settings domain.
- `hidden` launching for verification does not show a window or take focus.

## How to get to it (user POV)

- `./scripts/build-app.sh --test` builds `build/Quillo Test.app`; opening it starts a separate "Quillo Test".

## Driving it with verify scripts

- **Launch beside the real app.** Run `scripts/launch.sh` while the real Quillo is running. It prints `ready: pid …`.
- **Port.** `scripts/doctor.sh` shows `ok port 23121 owned by Quillo Test` and `info real Quillo on 23120: <pid>`; the two pids differ.
- **Hidden.** `osascript -e 'tell application "System Events" to get {visible, frontmost} of (first process whose bundle identifier is "com.inextro.paperlibrary.test")'` prints `false, false`.
- **Data.** `scripts/db.sh "select count(*) from items"` reads `PaperLibrary-Test/library.sqlite`; the real library is untouched.
- **Proof.** Save the doctor output and the osascript line to the evidence folder.

## Gotchas

- `/ping` answers `{"app":"Quillo",…}` for both apps. Tell them apart by the port owner pid, not by the ping body.
- A hidden app has no on-screen window, so `orca computer list-windows` may list none and screenshots fail. That is expected.
