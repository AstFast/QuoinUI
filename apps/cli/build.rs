use std::path::PathBuf;
use std::process::Command;

include!("../../build/icon.rs");

fn main() {
    let manifest = PathBuf::from(std::env::var_os("CARGO_MANIFEST_DIR").expect("manifest dir"));
    let svg = manifest.join("../../assets/app-icon.svg");
    println!("cargo:rerun-if-changed={}", svg.display());

    let out = PathBuf::from(std::env::var_os("OUT_DIR").expect("out dir"));
    let png_bytes = icon_png(&svg);

    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }

    let ico_path = out.join("app-icon.ico");
    fs::write(&ico_path, icon_ico(&png_bytes)).expect("write the Windows icon");

    let rc = out.join("quoin-icon.rc");
    let escaped = ico_path
        .display()
        .to_string()
        .replace('\\', "\\\\")
        .replace('"', "\\\"");
    if fs::write(&rc, format!("IDI_ICON ICON \"{escaped}\"\n")).is_err() {
        return;
    }

    let object = out.join("quoin-icon.o");
    match Command::new("windres")
        .args(["-O", "coff", "-i"])
        .arg(&rc)
        .arg("-o")
        .arg(&object)
        .output()
    {
        Ok(output) if output.status.success() => {
            println!("cargo:rustc-link-arg-bins={}", object.display());
        }
        Ok(output) => println!(
            "cargo:warning=windres failed; executable icon not embedded: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        ),
        Err(error) => {
            println!("cargo:warning=windres not found; executable icon not embedded ({error})")
        }
    }
}
