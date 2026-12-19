# Builds libcellmere_engine with cargo. Offline when CARGO_HOME is vendored (Flatpak).
cargo = find_program('cargo')

engine_lib = custom_target(
    'cellmere-engine',
    input: ['Cargo.toml', 'src/filter.rs', 'src/lib.rs', 'src/macros.rs', 'src/objects.rs', 'src/region.rs', 'src/save.rs', 'src/session.rs', 'src/view.rs'],
    output: 'libcellmere_engine.so',
    command: [
        find_program('sh'), '-c',
        'CARGO_TARGET_DIR="$1" "$2" build --release --locked --manifest-path "$3" && cp "$1/release/libcellmere_engine.so" "$4"',
        'sh',
        meson.current_build_dir() / 'cargo-target',
        cargo.full_path(),
        meson.current_source_dir() / 'Cargo.toml',
        '@OUTPUT@',
    ],
    build_always_stale: true,
    install: true,
    install_dir: join_paths(get_option('prefix'), get_option('libdir')),
)

engine_dep = declare_dependency(
    link_with: engine_lib,
    include_directories: include_directories('include'),
)
