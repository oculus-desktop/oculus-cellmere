// Give the cdylib a SONAME. Meson links the UI against it by path, so without a SONAME the binary
// records "engine/libcellmere_engine.so" as its dependency, which only resolves from the build tree.
fn main() {
    println!("cargo:rustc-cdylib-link-arg=-Wl,-soname,libcellmere_engine.so");
}
