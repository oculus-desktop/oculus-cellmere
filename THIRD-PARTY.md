# Third-party notices

## GridCraft (storytold/gridcraft)

Spreadsheet engine used through `engine/`. **MIT OR Apache-2.0**. Licence texts are in `third-party/gridcraft/`.

We build from [oculus-desktop/gridcraft](https://github.com/oculus-desktop/gridcraft), branch `oculus`, pinned in
`engine/Cargo.toml` at `f286fa187834802d67e41e5209a37fa6050a0bea`. It is
[matt123p/gridcraft](https://github.com/matt123p/gridcraft) `feat/tiny-vba-integration` (`c323f42b`), which adds Excel
VBA through tiny-vba, plus our fixes.

The ArtCraft and GridCraft names and logos are not used by Cellmere.

## tiny-vba (matt123p/tiny-vba)

VBA interpreter. **MIT OR Apache-2.0**. Licence texts are in `third-party/tiny-vba/`. We keep a copy at
[oculus-desktop/tiny-vba](https://github.com/oculus-desktop/tiny-vba), branch `oculus`: `v0.0.3` plus `Do` loops, `While`,
`Select Case`, `Public` variables across modules and a fix for running macros after an event. Pinned in `engine/Cargo.toml`.

## Bumping

1. Update the fork, run `cargo test --release -p gridcraft-vba` in it, and change both revs in `engine/Cargo.toml`.
2. Compare `engine/src/view.rs` with GridCraft's `crates/ui-egui/src/grid/cell_paint.rs`, which it follows.
3. `cargo test --release` in `engine/`, then re-copy the licence files.
