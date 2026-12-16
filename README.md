# Cellmere

A native Oculus Desktop spreadsheet. The UI is Vala, GTK4 and Granite and follows the elementary HIG. Workbooks are
calculated and read and written by the [GridCraft](https://github.com/storytold/gridcraft) engine (MIT OR Apache-2.0),
reached through a small C-ABI crate in `engine/`.

Cellmere is not affiliated with or endorsed by Microsoft. It is not an ArtCraft product, and it does not use ArtCraft's
name or logos.

**Status: in development, not released.**

## Macros

Excel (VBA) macros run through [tiny-vba](https://github.com/matt123p/tiny-vba), from our fork, once you enable them for a
file. They can use the open workbook, message boxes, input boxes, `Collection` and an in-memory `Scripting.Dictionary`. They get no
shell, DLL, file or network access; `ThisWorkbook.Save` asks you first. Public functions in standard modules can be
used in cell formulas, where they can only read the workbook.

This is an early macro engine and has not been compared against Excel. Not supported: UserForms, a VBA editor, file
statements (`Open`, `Print #`), `Declare`, copying a whole `Type` record with `=`, keeping class instances or `Type`
values in a `Collection` or `Dictionary`, and a number of other features. One statement it cannot read stops every macro in
that workbook, with the module and line shown.

## Building

Needs `meson`, `valac`, `cargo`/`rustc` 1.95 or later, `granite-9`, `gtk4`, `libadwaita-1` and `json-glib-1.0`.

```
meson setup build --prefix=/usr
ninja -C build
```

## Flatpak

```
flatpak-builder --install-deps-from=oculus --force-clean build-flatpak com.oculusdesktop.cellmere.yml
```

Regenerate `cargo-sources.json` with `flatpak-cargo-generator.py` whenever `engine/Cargo.lock` changes.

## Tests

```
cd engine && cargo test --release          # engine bridge
tools/test-headless.sh                     # meson tests in a headless compositor, never the live desktop
tools/a11y-check.sh                        # every control has a name, over AT-SPI
```

## Layout

- `engine/`: Rust `cellmere-engine` cdylib (C ABI), `engine/include/cellmere-engine.h`
- `vapi/`: Vala bindings for the engine
- `src/`: GTK4/Granite UI
- `data/`: desktop file, AppStream metainfo, GSettings schema, icons

See THIRD-PARTY.md for upstream notices.
