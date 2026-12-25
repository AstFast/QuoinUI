# QuoinUI fonts

`quoin-ui-fonts` owns font resources, regional selection, host font discovery and caches for the UI frontends. The 16 regional BBFs and their licenses remain in `../../assets/fonts/quoin`; they are embedded directly from there. No copy is staged into QuoinHLE.

QuoinHLE owns resource-independent font code: BBF parsing, rasterization, resizing, encoding, metrics, glyph rendering and installation of caller-supplied faces. Its handwritten 5×8 fallback remains code, without a font file dependency.

Install the defaults before the module or any guest library runs:

```rust
quoin::library::boot_at_with_spec_with(
    &entry, screen, device.as_ref(), platform, carrier,
    |runtime| {
        quoin_ui_fonts::install(runtime, &[]);
        Ok(())
    },
)?;
```

`install_with_region(runtime, keep, region)` supports explicit English, Chinese, Japanese or Korean faces. `None` follows the device encoding. `keep` lists designators already supplied by the frontend, so custom fonts remain intact. Character decoding stays with the core/device profile.

Hosts with their own resources can skip this crate and call `quoin::systemfont::install_from_provider`, supplying parsed faces by pixel height. The core does not know where those faces came from.

Migration:

- `quoin::systemfont::install` → `quoin_ui_fonts::install`.
- `quoin::systemfont::wide_face` → `quoin_ui_fonts::wide_face`.
- `quoin::platform::fonts` → `quoin_ui_fonts::discovery`.
- Host font selection setters now belong to `quoin_ui_fonts`.
- The regional override is passed to the UI installer; it is no longer a field of `Runtime`.

Checks from the workspace root:

```powershell
node QuoinUI/tools/check-font-boundary.mjs
node QuoinUI/tools/check-builtin-fonts.mjs
cargo test --manifest-path QuoinHLE/Cargo.toml --lib --offline
cargo test --manifest-path QuoinUI/Cargo.toml -p quoin-ui-fonts --offline
node QuoinUI/tools/check-packaged-fonts.mjs --qt QuoinUI/out/qt/quoin_desktop.exe --web QuoinUI/out/web
```

The packaged-artifact check compares all 16 complete BBFs against the final EXE/WASM bytes,
checks source manifest hashes, and parses each face through the production WASM API.
`--qt` and `--web` can also point to relocated deployment copies. Neither runtime needs
an external `assets/fonts` folder; retain the embedded or shipped font notices.

Qt's `qt.conf` uses relative deployment paths. When running `windeployqt`, retain/copy
`apps/qt/qt/qt.conf` beside the final EXE after deployment. The application imports its own `Quoin`
module from the EXE's resource system. Do not ship a generated config with absolute paths
to a developer's build folder. Qt libraries, plugins and Qt Quick modules must still be deployed.

