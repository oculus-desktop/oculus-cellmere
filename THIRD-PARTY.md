# Third-party notices

## GridCraft (storytold/gridcraft)

Spreadsheet engine used through `engine/`. **MIT OR Apache-2.0**. Licence texts are in `third-party/gridcraft/`.

We build from [oculus-desktop/gridcraft](https://github.com/oculus-desktop/gridcraft), branch `oculus`, pinned in
`engine/Cargo.toml` at `ad1ea8a58cf2ad5ed99b2b8ec92587c48bb0c270`. It is based on the GridCraft v0.20.0 release
(`684d86b7`) and adds Excel VBA through tiny-vba
([matt123p/gridcraft](https://github.com/matt123p/gridcraft) `feat/tiny-vba-integration`), plus our fixes.

The ArtCraft and GridCraft names and logos are not used by Cellmere.

## tiny-vba (matt123p/tiny-vba)

VBA interpreter. **MIT OR Apache-2.0**. Licence texts are in `third-party/tiny-vba/`. We keep a copy at
[oculus-desktop/tiny-vba](https://github.com/oculus-desktop/tiny-vba), branch `oculus`: `v0.0.3` plus `Do` loops, `While`,
`Select Case`, `Public` variables across modules and a fix for running macros after an event. Pinned in `engine/Cargo.toml`.

## Bumping

1. Update the fork, run `cargo test --release -p gridcraft-vba` in it, and change both revs in `engine/Cargo.toml`.
2. Compare `engine/src/view.rs` with GridCraft's `crates/ui-egui/src/grid/cell_paint.rs`, which it follows.
3. `cargo test --release` in `engine/`, then re-copy the licence files.
