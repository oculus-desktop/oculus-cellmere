# Cellmere

A native Oculus Desktop spreadsheet. The UI is Vala, GTK4 and Granite and follows the elementary HIG. Workbooks are
calculated and read and written by the [GridCraft](https://github.com/storytold/gridcraft) engine (MIT OR Apache-2.0),
reached through a small C-ABI crate in `engine/`.

Cellmere is not affiliated with or endorsed by Microsoft. It is not an ArtCraft product, and it does not use ArtCraft's
name or logos.

**Status: in development, not released.**

## Building

Needs `meson`, `valac`, `cargo`/`rustc` 1.95 or later, `granite-9`, `gtk4`, `libadwaita-1` and `json-glib-1.0`.

```
meson setup build --prefix=/usr
ninja -C build
```

## Tests

```
cd engine && cargo test --release          # engine bridge
tools/test-headless.sh                     # meson tests in a headless compositor, never the live desktop
```

## Layout

- `engine/`: Rust `cellmere-engine` cdylib (C ABI), `engine/include/cellmere-engine.h`
- `vapi/`: Vala bindings for the engine
- `src/`: GTK4/Granite UI
- `data/`: desktop file, AppStream metainfo, GSettings schema, icons

See THIRD-PARTY.md for upstream notices.
