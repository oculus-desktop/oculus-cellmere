# Cellmere

Spreadsheet for Oculus Desktop; sibling of `oculus-quill`, whose UI conventions it follows (elementary HIG, Granite
dialogs, no libadwaita sheets).

- Build in the toolbox (`../oc meson …`, `../oc cargo …`). The host has no toolchain.
- GUI tests only through `tools/test-headless.sh`. Never on the live desktop.
- Sandbox: no filesystem or network permission. Everything outside the app goes through a portal.
- Engine changes belong in `oculus-desktop/gridcraft` (downstream only), then bump the pinned rev.
- Conventional Commits, `git commit -s`.
