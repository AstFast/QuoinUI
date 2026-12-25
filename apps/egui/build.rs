use std::path::PathBuf;

include!("../../build/icon.rs");

fn main() {
    let manifest = PathBuf::from(std::env::var_os("CARGO_MANIFEST_DIR").expect("manifest dir"));
    let svg = manifest.join("../../assets/app-icon.svg");
    println!("cargo:rerun-if-changed={}", svg.display());

    let png_bytes = icon_png(&svg);
    let out = PathBuf::from(std::env::var_os("OUT_DIR").expect("out dir"));
    fs::write(out.join("app-icon-256.png"), &png_bytes).expect("write the window icon PNG");
}
