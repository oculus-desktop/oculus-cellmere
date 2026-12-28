# Cellmere

Spreadsheet for Oculus Desktop; sibling of `oculus-quill`, whose UI conventions it follows (elementary HIG, Granite
dialogs, no libadwaita sheets).

- Build in the toolbox (`../oc meson …`, `../oc cargo …`). The host has no toolchain.
- GUI tests only through `tools/test-headless.sh`. Never on the live desktop.
- Sandbox: no filesystem or network permission. Everything outside the app goes through a portal.
- Engine changes belong in `oculus-desktop/gridcraft` (downstream only), then bump the pinned rev.
- Conventional Commits, `git commit -s`.
- Never write a version number: it is the 27.0-N tag CI puts on each release (`oculus-craft/tools/app-version.sh`).
  New release notes go in a `<release version="@VERSION@" date="@DATE@">` entry at the top of the metainfo; give the
  previous one the tag it shipped as.
- `meson test` runs the Vala tests and the engine bridge's cargo tests (`--suite rust` for those alone).
