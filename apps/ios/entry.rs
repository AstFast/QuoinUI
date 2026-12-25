// iOS entry template. This file is not compiled by the desktop build.
//
// Build the Rust side for `aarch64-apple-ios`, link it into the Xcode app, and call
// `quoin_ios_start` from the app delegate. `HOME` is the app sandbox on iOS; the data directory
// must stay inside it and never be derived from a desktop executable path.

#![cfg(target_os = "ios")]

use std::path::PathBuf;

#[no_mangle]
pub extern "C" fn quoin_ios_start() {
    if let Some(home) = std::env::var_os("HOME") {
        quoin::platform::set_data_dir(
            PathBuf::from(home).join("Library/Application Support/quoin"),
        );
    }
    quoin::platform::set_ui_lang("en");

    // The library is the device tree under the sandbox's data directory, where `--install` puts a
    // pack. `Game/` was the folder this template read before that layout and is no longer consulted.
    let root = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."))
        .join("Library/Application Support/quoin/device/fs/mod");
    let _ = quoin::manager::run(&root, "graphite", None);
}
