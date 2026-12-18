# Pure arithmetic: no display needed.
geometry_test = executable(
    'test-geometry',
    'GeometryTest.vala',
    geometry_sources,
    dependencies: [dependency('glib-2.0'), dependency('gobject-2.0'), dependency('json-glib-1.0'),
                   meson.get_compiler('c').find_library('m')],
    build_by_default: false,
)
test('geometry', geometry_test)

# Drives the real window; run through tools/test-headless.sh, never on the live desktop. Exits 77
# (skipped) without CELLMERE_HEADLESS. GSETTINGS_BACKEND=memory leaves the user's settings alone.
ui_smoke_test = executable(
    'test-ui-smoke',
    app_sources,
    'UiSmoke.vala',
    config_file,
    dependencies: app_deps,
    vala_args: craft_vala_args,
    build_by_default: false,
)
test(
    'ui-smoke',
    ui_smoke_test,
    env: [
        'GSETTINGS_BACKEND=memory',
        'CELLMERE_FIXTURES=' + meson.project_source_root() / 'engine' / 'tests' / 'fixtures',
        'GSETTINGS_SCHEMA_DIR=' + meson.project_build_root() / 'data',
    ],
    timeout: 120,
    is_parallel: false,
)
