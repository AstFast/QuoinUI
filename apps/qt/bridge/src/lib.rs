//! The C ABI the desktop front end links against.
//!
//! Two jobs, deliberately small:
//!
//! - `quoin_scan` reads the library through the core's own scanner, so the
//!   window and the command line cannot disagree about a pack's name or size.
//! - `quoin_demo_*` produces an animated frame with no guest module behind it.
//!   The window has to be buildable and measurable without running a pack, and
//!   this is that seam.
//!
//! Nothing here starts a guest session yet. Ownership stays on one side: the
//! scan result is a C string freed by `quoin_string_free`, and a demo handle is
//! freed by `quoin_demo_free`. The caller may use each handle from one thread.

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;

use serde::Serialize;

mod zip;
mod log_privacy;

mod game_import;
#[cfg(debug_assertions)]
mod diagnostics;

/// Import selected complete folders and ZIP packages. Root is the handset fs root.
#[no_mangle]
pub unsafe extern "C" fn quoin_install_games(paths: *const c_char, root: *const c_char) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if paths.is_null() || root.is_null() { return serde_json::json!({"error":"missing arguments"}); }
        let paths: Vec<String> = match serde_json::from_slice(CStr::from_ptr(paths).to_bytes()) { Ok(p) => p, Err(e) => return serde_json::json!({"error":e.to_string()}) };
        if paths.len() > 256 { return serde_json::json!({"error":"select at most 256 packages per batch"}); }
        let target = PathBuf::from(CStr::from_ptr(root).to_string_lossy().into_owned());
        let results: Vec<_> = paths.iter().flat_map(|path| game_import::import(Path::new(path), &target)).collect();
        serde_json::json!({"results":results})
    })).unwrap_or_else(|_| serde_json::json!({"error":"import failed"}));
    CString::new(result.to_string()).unwrap_or_default().into_raw()
}

#[derive(Serialize)]
struct PackDto {
    title: String,
    /// The name, version and attribution the pack's own manifest declares. `title` is the module file
    /// name and stays the pack's identity; these are what to show beside it.
    name: Option<String>,
    vendor: Option<String>,
    version: Option<String>,
    build: String,
    path: String,
    width: Option<u16>,
    height: Option<u16>,
    /// The pack's own picture, written out as a PNG this window can load, and its pixel size so the
    /// list can draw it at its own scale instead of stretching it over a banner. `None` means the pack
    /// carries no picture this host can read — which is a blank space, not a missing game.
    icon: Option<IconDto>,
    /// True when the pack's manifest declares no applet: the shape of a module meant to be loaded by
    /// another one. A declaration, not a verdict — the list marks it and still offers the launch.
    library: bool,
}

#[derive(Serialize)]
struct IconDto {
    path: String,
    width: u32,
    height: u32,
}

#[derive(Serialize)]
struct ScanDto {
    packs: Vec<PackDto>,
    error: Option<String>,
}

#[no_mangle]
pub extern "C" fn quoin_bridge_version() -> *const c_char {
    // The kernel's own string, at the symbol it publishes for exactly this. A copy here would be a
    // second version to forget about, and the window shows this one as the core's.
    quoin::QUOIN_VERSION.as_ptr().cast()
}

#[no_mangle]
pub extern "C" fn quoin_avk_code(name_utf8: *const c_char) -> u32 {
    if name_utf8.is_null() {
        return 0;
    }
    let name = unsafe { CStr::from_ptr(name_utf8) }
        .to_string_lossy()
        .into_owned();
    catch_unwind(AssertUnwindSafe(|| quoin::keymap::avk(&name))).unwrap_or(0)
}

/// A device document as the core writes it.
///
/// `path` names a device file; NULL means the built-in handset. The text is the same document
/// `device_file::save` writes — sections, notes and all — so the window can edit it and hand it back
/// without the two sides disagreeing about what the format is.
#[no_mangle]
pub extern "C" fn quoin_device_profile(path_utf8: *const c_char) -> *mut c_char {
    let loaded = if path_utf8.is_null() {
        Ok(quoin::device::DeviceProfile::standard())
    } else {
        let path = unsafe { CStr::from_ptr(path_utf8) }
            .to_string_lossy()
            .into_owned();
        read_device_profile(Path::new(&path))
    };
    let text = match loaded {
        Ok(profile) => quoin::device_file::to_text(&profile),
        Err(error) => format!("{{\"error\":{}}}", serde_json::Value::String(error)),
    };
    CString::new(text).unwrap_or_default().into_raw()
}

fn read_device_profile(path: &Path) -> Result<quoin::device::DeviceProfile, String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let value = quoin::json::parse(&text).map_err(|e| format!("{}: {e}", path.display()))?;
    quoin::device_file::from_json(&value).map_err(|e| format!("{}: {e}", path.display()))
}

#[test]
fn reading_a_missing_device_profile_does_not_create_a_default() {
    let stamp = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
    let path = std::env::temp_dir().join(format!("quoin-missing-device-{}-{stamp}.json", std::process::id()));
    assert!(read_device_profile(&path).is_err());
    assert!(!path.exists());
}

/// Whether a device document would load: an empty string when it would, the reader's own words when
/// it would not. The editor asks before it writes, so a saved file is always one a run can open.
#[no_mangle]
pub extern "C" fn quoin_device_check(text_utf8: *const c_char) -> *mut c_char {
    let verdict = if text_utf8.is_null() {
        "no document was given".to_string()
    } else {
        let text = unsafe { CStr::from_ptr(text_utf8) }
            .to_string_lossy()
            .into_owned();
        match quoin::json::parse(&text).map_err(|e| e.to_string()) {
            Ok(value) => quoin::device_file::from_json(&value)
                .map(|_| String::new())
                .unwrap_or_else(|e| e),
            Err(error) => error,
        }
    };
    CString::new(verdict).unwrap_or_default().into_raw()
}

/// What an authorization profile says, as JSON: `{"ok":true,"subscriber":…,"user":…,
/// "default":"deny","apps":[{"id":…,"mode":…,"note":…}]}`, or `{"ok":false,"error":…}`.
///
/// The page shows the subscriber and the default rather than letting a person believe a file
/// authorizes something it does not; the reader is the core's, so what the page prints is exactly
/// what a run would decide.
#[no_mangle]
pub extern "C" fn quoin_auth_describe(path_utf8: *const c_char) -> *mut c_char {
    let text = if path_utf8.is_null() {
        serde_json::json!({"ok": false, "error": "no profile was given"}).to_string()
    } else {
        let path = unsafe { CStr::from_ptr(path_utf8) }
            .to_string_lossy()
            .into_owned();
        match quoin::auth::Profile::read(Path::new(&path)) {
            Ok(profile) => serde_json::json!({
                "ok": true,
                "subscriber": profile.subscriber_number,
                "user": profile.user_id,
                "default": profile.default.name(),
                "apps": profile
                    .apps
                    .iter()
                    .map(|rule| serde_json::json!({
                        "id": rule.id,
                        "mode": rule.mode.name(),
                        "note": rule.note,
                    }))
                    .collect::<Vec<_>>(),
            })
            .to_string(),
            Err(error) => serde_json::json!({"ok": false, "error": error}).to_string(),
        }
    };
    CString::new(text).unwrap_or_default().into_raw()
}

/// Whether an authorization document would load: empty when it would, the reader's own words when
/// it would not. Same contract as `quoin_device_check`.
#[no_mangle]
pub extern "C" fn quoin_auth_check(text_utf8: *const c_char) -> *mut c_char {
    let verdict = if text_utf8.is_null() {
        "no document was given".to_string()
    } else {
        let text = unsafe { CStr::from_ptr(text_utf8) }
            .to_string_lossy()
            .into_owned();
        // The core's own reader parses and validates in one step, so the editor cannot accept a
        // document a run would reject.
        match quoin::auth::Profile::from_json(&text, Path::new("<editor>")) {
            Ok(_) => String::new(),
            Err(error) => error,
        }
    };
    CString::new(verdict).unwrap_or_default().into_raw()
}

/// Which audio decoders this build carries, and which one a run uses.
///
/// The window cannot choose a backend the binary does not contain, so it asks rather than assuming:
/// `ffmpeg` and `vgmstream` are non-default cargo features and the desktop bridge links the core
/// with `default-features = false`.
#[no_mangle]
pub extern "C" fn quoin_audio_info() -> *mut c_char {
    let backends: Vec<serde_json::Value> = quoin::audio::AudioBackend::ALL
        .iter()
        .map(|backend| {
            serde_json::json!({
                "name": backend.name(),
                "label": backend.label(),
                "available": backend.available(),
            })
        })
        .collect();
    let info = serde_json::json!({
        "active": "rust",
        "backends": backends,
        "ffmpeg_built": quoin::audio::AudioBackend::Ffmpeg.available(),
        "vgmstream_built": quoin::audio::AudioBackend::Vgmstream.available(),
    });
    CString::new(info.to_string()).unwrap_or_default().into_raw()
}

/// Bundle `entries` (a JSON array of `{"name": "...", "source": "..."}`) into `target`.
///
/// Returns the number of names written, or a negative value on failure, with the reason readable
/// through `quoin_zip_error`.
#[no_mangle]
pub extern "C" fn quoin_zip_pack(entries_json: *const c_char, target_utf8: *const c_char) -> i32 {
    if entries_json.is_null() || target_utf8.is_null() {
        return fail_zip("no entries or no target were given".to_string());
    }
    let json = unsafe { CStr::from_ptr(entries_json) }
        .to_string_lossy()
        .into_owned();
    let target = unsafe { CStr::from_ptr(target_utf8) }
        .to_string_lossy()
        .into_owned();

    let values: Vec<serde_json::Value> = match serde_json::from_str(&json) {
        Ok(values) => values,
        Err(error) => return fail_zip(format!("entries: {error}")),
    };
    let entries: Vec<zip::Entry> = values
        .iter()
        .filter_map(|value| {
            Some(zip::Entry {
                name: value.get("name")?.as_str()?.to_string(),
                source: PathBuf::from(value.get("source")?.as_str()?),
            })
        })
        .collect();
    match zip::write(Path::new(&target), &entries) {
        Ok(count) => count as i32,
        Err(error) => fail_zip(error),
    }
}

/// Unpack `archive` into `destination`, refusing names that would leave it.
#[no_mangle]
pub extern "C" fn quoin_zip_unpack(
    archive_utf8: *const c_char,
    destination_utf8: *const c_char,
) -> i32 {
    if archive_utf8.is_null() || destination_utf8.is_null() {
        return fail_zip("no archive or no destination were given".to_string());
    }
    let archive = unsafe { CStr::from_ptr(archive_utf8) }
        .to_string_lossy()
        .into_owned();
    let destination = unsafe { CStr::from_ptr(destination_utf8) }
        .to_string_lossy()
        .into_owned();

    match zip::extract_flat(Path::new(&archive), Path::new(&destination)) {
        Ok(written) => written as i32,
        Err(error) => fail_zip(error),
    }
}

static ZIP_ERROR: std::sync::Mutex<Option<String>> = std::sync::Mutex::new(None);

fn fail_zip(message: String) -> i32 {
    if let Ok(mut slot) = ZIP_ERROR.lock() {
        *slot = Some(message);
    }
    -1
}

/// The reason the last zip call failed, or an empty string.
#[no_mangle]
pub extern "C" fn quoin_zip_error() -> *mut c_char {
    let message = ZIP_ERROR
        .lock()
        .ok()
        .and_then(|mut slot| slot.take())
        .unwrap_or_default();
    CString::new(message).unwrap_or_default().into_raw()
}

#[no_mangle]
pub extern "C" fn quoin_scan(root_utf8: *const c_char) -> *mut c_char {
    if root_utf8.is_null() {
        return std::ptr::null_mut();
    }
    let root = unsafe { CStr::from_ptr(root_utf8) }
        .to_string_lossy()
        .into_owned();
    let dto = catch_unwind(AssertUnwindSafe(|| scan(&root))).unwrap_or_else(|_| ScanDto {
        packs: Vec::new(),
        error: Some("the library scan panicked".into()),
    });
    encode(&dto)
}

fn scan(root: &str) -> ScanDto {
    let path = Path::new(root);
    if !path.is_dir() {
        return ScanDto {
            packs: Vec::new(),
            error: Some(format!("{} is not a directory", path.display())),
        };
    }
    let packs = quoin::library::scan(path)
        .into_iter()
        .map(|entry| pack_dto(entry, None))
        .collect();
    ScanDto { packs, error: None }
}

fn encode(dto: &ScanDto) -> *mut c_char {
    let json = serde_json::to_string(dto).unwrap_or_else(|_| {
        "{\"packs\":[],\"error\":\"the library scan could not be encoded\"}".into()
    });
    CString::new(json)
        .unwrap_or_else(|_| {
            CString::new("{\"packs\":[],\"error\":\"the library scan produced a NUL\"}").unwrap()
        })
        .into_raw()
}

/// One library walk in flight, handed out one pack at a time.
///
/// The window paints the list as it reads it, and a progress bar needs the denominator before the
/// first manifest is opened. [`quoin::library::Scanner`] gives that split: its walk is cheap and knows
/// the count, and each call here reads exactly one pack — its manifest, its build, and the picture it
/// carries for itself.
pub struct ScanJob {
    scanner: quoin::library::Scanner,
    /// Where the packs' icons are written for the window to load, when the caller named a directory.
    icons: Option<PathBuf>,
}

/// Start a streaming scan of `root_utf8`; icons are written as PNG into `icons_utf8` (NULL for none).
/// The caller owns the job and releases it with [`quoin_scan_free`]. Returns NULL only for a NULL root.
#[no_mangle]
pub extern "C" fn quoin_scan_begin(
    root_utf8: *const c_char,
    icons_utf8: *const c_char,
) -> *mut ScanJob {
    if root_utf8.is_null() {
        return std::ptr::null_mut();
    }
    let root = unsafe { CStr::from_ptr(root_utf8) }
        .to_string_lossy()
        .into_owned();
    let icons = if icons_utf8.is_null() {
        None
    } else {
        let dir = PathBuf::from(
            unsafe { CStr::from_ptr(icons_utf8) }
                .to_string_lossy()
                .into_owned(),
        );
        // A cache that cannot be created costs the pictures, not the list.
        std::fs::create_dir_all(&dir).ok().map(|()| {
            prune_stale_icons(&dir);
            dir
        })
    };
    let scanner = catch_unwind(AssertUnwindSafe(|| {
        quoin::library::Scanner::new(Path::new(&root))
    }))
    .unwrap_or_else(|_| quoin::library::Scanner::new(Path::new("")));
    Box::into_raw(Box::new(ScanJob { scanner, icons }))
}

/// How many packs the walk found: the denominator of the caller's progress bar.
#[no_mangle]
pub extern "C" fn quoin_scan_total(job: *mut ScanJob) -> u32 {
    if job.is_null() {
        return 0;
    }
    let job = unsafe { &*job };
    u32::try_from(job.scanner.total()).unwrap_or(u32::MAX)
}

/// The next pack as one JSON object, or NULL when the list is exhausted. Free with quoin_string_free.
#[no_mangle]
pub extern "C" fn quoin_scan_next(job: *mut ScanJob) -> *mut c_char {
    if job.is_null() {
        return std::ptr::null_mut();
    }
    let job = unsafe { &mut *job };
    let Some(entry) = job.scanner.next() else {
        return std::ptr::null_mut();
    };
    // One unreadable picture must not end the scan: the pack is still a game.
    let dto = catch_unwind(AssertUnwindSafe(|| pack_dto(entry, job.icons.as_deref())))
        .unwrap_or_else(|_| PackDto {
            title: String::new(),
            name: None,
            vendor: None,
            version: None,
            build: String::new(),
            path: String::new(),
            width: None,
            height: None,
            icon: None,
            // The pack was unreadable, so nothing is claimed about it: a broken manifest and a missing
            // one are different facts, and marking it a library on a decode failure would be a guess.
            library: false,
        });
    let json = serde_json::to_string(&dto).unwrap_or_else(|_| "{}".into());
    CString::new(json)
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

/// Release a job. A scan that is no longer wanted is freed the same way; the caller stops asking for
/// packs first.
#[no_mangle]
pub extern "C" fn quoin_scan_free(job: *mut ScanJob) {
    if !job.is_null() {
        drop(unsafe { Box::from_raw(job) });
    }
}

/// The DTO the window parses, with the pack's icon written out beside the library when a cache
/// directory was named.
fn pack_dto(entry: quoin::library::Entry, icons: Option<&Path>) -> PackDto {
    let icon = entry.icon.as_ref().and_then(|icon| {
        let dir = icons?;
        let key = entry.mod_path.to_string_lossy();
        write_icon(icon, dir, &key)
    });
    PackDto {
        title: entry.title,
        name: entry.app_name,
        vendor: entry.vendor,
        version: entry.version,
        build: entry.build,
        path: entry.mod_path.to_string_lossy().into_owned(),
        width: entry.screen.map(|(width, _)| width),
        height: entry.screen.map(|(_, height)| height),
        icon,
        library: entry.applet.is_none(),
    }
}

/// A pack's own picture as a PNG in the cache, named after the module path it belongs to.
fn write_icon(icon: &quoin::library::Icon, dir: &Path, key: &str) -> Option<IconDto> {
    let path = dir.join(format!("{:016x}.png", fnv1a(key)));
    let file = std::fs::File::create(&path).ok()?;
    let mut encoder = png::Encoder::new(
        std::io::BufWriter::new(file),
        u32::try_from(icon.width).ok()?,
        u32::try_from(icon.height).ok()?,
    );
    encoder.set_color(png::ColorType::Rgb);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder.write_header().ok()?;
    writer.write_image_data(&icon.rgb).ok()?;
    Some(IconDto {
        path: path.to_string_lossy().into_owned(),
        width: u32::try_from(icon.width).ok()?,
        height: u32::try_from(icon.height).ok()?,
    })
}

/// Pictures left behind by packs that have since left the library. They are not deleted on sight: a
/// second window can be showing them while this one scans, and a file that is still referenced is
/// cheaper to keep for a day than to break under a reader.
fn prune_stale_icons(dir: &Path) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    let cutoff = std::time::SystemTime::now()
        .checked_sub(std::time::Duration::from_secs(24 * 60 * 60));
    let Some(cutoff) = cutoff else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|extension| extension.to_str()) != Some("png") {
            continue;
        }
        let old = std::fs::metadata(&path)
            .and_then(|metadata| metadata.modified())
            .map(|written| written < cutoff)
            .unwrap_or(false);
        if old {
            let _ = std::fs::remove_file(path);
        }
    }
}

/// FNV-1a: the cache file name for one module path. Not a security property, just a short name that
/// does not collide between the packs of one library.
fn fnv1a(text: &str) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in text.as_bytes() {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// The faces the window's font page selected, installed under their designators.
///
/// `fonts_json` is `{"normal": "...", "bold": "...", "large": "..."}` and any key may be absent or
/// empty, which leaves that designator to the machine's own font. The optional `normal_px`,
/// `large_px` and `brewfonts_px` entries name the cells those faces are rasterized at; the last is
/// the eleven `AEECLSID_BREWFONTS` classes in order. `advance_px` condenses every installed face
/// horizontally to that advance while keeping its cell height. The returned ids are the ones this
/// call filled: `systemfont::install` treats them as the caller's choice and leaves them alone.
unsafe fn install_fonts(
    rt: &mut quoin::runtime::Runtime,
    fonts_json: *const c_char,
) -> Result<Vec<u32>, String> {
    use quoin::abi::generated as g;
    if fonts_json.is_null() {
        quoin_ui_fonts::install(rt, &[]);
        return Ok(Vec::new());
    }
    let text = CStr::from_ptr(fonts_json)
        .to_string_lossy()
        .into_owned();
    let parsed: serde_json::Value = serde_json::from_str(&text)
        .map_err(|e| format!("the font selection could not be read: {e}"))?;
    let region = match parsed.get("locale").and_then(|v| v.as_str()) {
        None | Some("auto") => None,
        Some("en") => Some(quoin_ui_fonts::Region::English),
        Some("zh") => Some(quoin_ui_fonts::Region::Chinese),
        Some("ja") => Some(quoin_ui_fonts::Region::Japanese),
        Some("ko") => Some(quoin_ui_fonts::Region::Korean),
        Some(other) => return Err(format!("unknown built-in font locale: {other}")),
    };
    // The sizes are a tuning choice from the window, not a measurement the host claims. A value
    // outside the range the command line accepts is ignored rather than clamped into a different
    // face than the one the person asked for.
    let size = |value: Option<&serde_json::Value>| -> Option<u16> {
        value
            .and_then(|v| v.as_u64())
            .and_then(|px| u16::try_from(px).ok())
            .filter(|px| (4..=128).contains(px))
    };
    if let Some(px) = size(parsed.get("normal_px")) {
        rt.device.font_normal = px;
    }
    if let Some(px) = size(parsed.get("large_px")) {
        rt.device.font_large = px;
    }
    if let Some(px) = size(parsed.get("advance_px")) {
        rt.font_advance_px = Some(px);
    }
    if let Some(list) = parsed.get("brewfonts_px").and_then(|v| v.as_array()) {
        for (index, value) in list.iter().take(11).enumerate() {
            if let Some(px) = size(Some(value)) {
                rt.font_class_px
                    .insert(g::AEECLSID_BREWFONTS + index as u32, px);
            }
        }
    }
    let mut keep = Vec::new();
    for (key, designator) in [
        ("normal", g::AEE_FONT_NORMAL),
        ("bold", g::AEE_FONT_BOLD),
        ("large", g::AEE_FONT_LARGE),
    ] {
        let Some(path) = parsed.get(key).and_then(|value| value.as_str()) else {
            continue;
        };
        if path.is_empty() {
            continue;
        }
        let bytes = std::fs::read(path).map_err(|e| format!("read {path}: {e}"))?;
        let mut face = quoin::bbf::Bbf::parse(&bytes).map_err(|e| format!("{path}: {e}"))?;
        if let Some(px) = rt.font_advance_px {
            if let Some(narrow) = face.condensed(px) {
                face = narrow;
            }
        }
        rt.display
            .install_face(designator, quoin::font::Face::Bbf(Arc::new(face)));
        keep.push(designator);
    }
    quoin_ui_fonts::install_with_region(rt, &keep, region);
    Ok(keep)
}

#[test]
fn native_builtin_font_selection_reaches_runtime() {
    let mut rt = quoin::runtime::Runtime::new();
    let japanese = CString::new(r#"{"locale":"ja"}"#).unwrap();
    assert!(unsafe { install_fonts(&mut rt, japanese.as_ptr()) }.unwrap().is_empty());
    let Some(quoin::font::Face::Bbf(face)) = rt.display.face(quoin::abi::generated::AEE_FONT_NORMAL) else { panic!("missing Japanese font") };
    assert_eq!(face.header().glyph_count, 28131);
    let automatic = CString::new(r#"{"locale":"auto"}"#).unwrap();
    unsafe { install_fonts(&mut rt, automatic.as_ptr()) }.unwrap();
    let Some(quoin::font::Face::Bbf(face)) = rt.display.face(quoin::abi::generated::AEE_FONT_NORMAL) else { panic!("missing automatic font") };
    assert_eq!(face.header().glyph_count, 27942);
    let invalid = CString::new(r#"{"locale":"invalid"}"#).unwrap();
    assert!(unsafe { install_fonts(&mut rt, invalid.as_ptr()) }.is_err());
}

/// Turn a TrueType/OpenType file into the bitmap container a run reads, at `size` pixels.
///
/// The window's font page hands a person's `.ttf`/`.otf` to this instead of making them run the
/// command line first. Returns one JSON object: `{"ok":true,"cell":16,"glyphs":1234,
/// "outsideBmp":0}` or `{"ok":false,"error":"..."}`. Free with quoin_string_free.
#[no_mangle]
pub extern "C" fn quoin_font_convert(
    source_utf8: *const c_char,
    target_utf8: *const c_char,
    size: u32,
) -> *mut c_char {
    if source_utf8.is_null() || target_utf8.is_null() {
        return std::ptr::null_mut();
    }
    let source = unsafe { CStr::from_ptr(source_utf8) }
        .to_string_lossy()
        .into_owned();
    let target = unsafe { CStr::from_ptr(target_utf8) }
        .to_string_lossy()
        .into_owned();
    let answer = catch_unwind(AssertUnwindSafe(
        || -> Result<serde_json::Value, String> {
            let data = std::fs::read(&source).map_err(|e| format!("read {source}: {e}"))?;
            let mut options = quoin::makebbf::Options::default();
            options.size = u16::try_from(size.clamp(4, 128)).unwrap_or(16);
            let (bytes, report) = quoin::makebbf::from_ttf(&data, &options)?;
            std::fs::write(&target, &bytes).map_err(|e| format!("write {target}: {e}"))?;
            let cell = quoin::bbf::Bbf::parse(&bytes)
                .map(|face| face.height())
                .unwrap_or(options.size);
            Ok(serde_json::json!({
                "ok": true,
                "cell": cell,
                "glyphs": report.glyphs,
                "outsideBmp": report.outside_bmp,
            }))
        },
    ))
    .unwrap_or_else(|_| Err("the font conversion panicked".into()));
    let value = match answer {
        Ok(value) => value,
        Err(error) => serde_json::json!({ "ok": false, "error": error }),
    };
    CString::new(value.to_string())
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

/// What a bitmap font says about itself: `{"ok":true,"cell":H,"ascent":A}` or
/// `{"ok":false,"error":"..."}`. The page shows the cell so two faces of the same name can be told
/// apart; a file that will not parse is reported as such rather than offered as a choice. Free with
/// quoin_string_free.
#[no_mangle]
pub extern "C" fn quoin_font_describe(path_utf8: *const c_char) -> *mut c_char {
    if path_utf8.is_null() {
        return std::ptr::null_mut();
    }
    let path = unsafe { CStr::from_ptr(path_utf8) }
        .to_string_lossy()
        .into_owned();
    let answer = catch_unwind(AssertUnwindSafe(|| -> Result<serde_json::Value, String> {
        let bytes = std::fs::read(&path).map_err(|e| format!("read {path}: {e}"))?;
        let face = quoin::bbf::Bbf::parse(&bytes).map_err(|e| format!("{path}: {e}"))?;
        Ok(serde_json::json!({
            "ok": true,
            "cell": face.height(),
            "ascent": face.ascent(),
        }))
    }))
    .unwrap_or_else(|_| Err("the font reader panicked".into()));
    let value = match answer {
        Ok(value) => value,
        Err(error) => serde_json::json!({ "ok": false, "error": error }),
    };
    CString::new(value.to_string())
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn quoin_string_free(text: *mut c_char) {
    if !text.is_null() {
        drop(CString::from_raw(text));
    }
}

#[repr(C)]
pub struct QuoinFrameInfo {
    pub width: u32,
    pub height: u32,
    pub presentations: u32,
    pub format: u32,
}

pub struct Demo {
    width: u32,
    height: u32,
    presentations: u32,
    start: Instant,
    last_code: u32,
    last_modifiers: u32,
    last_down: bool,
}

#[no_mangle]
pub extern "C" fn quoin_demo_new(width: u32, height: u32) -> *mut Demo {
    let width = if width == 0 { 240 } else { width.min(4096) };
    let height = if height == 0 { 320 } else { height.min(4096) };
    Box::into_raw(Box::new(Demo {
        width,
        height,
        presentations: 0,
        start: Instant::now(),
        last_code: 0,
        last_modifiers: 0,
        last_down: false,
    }))
}

#[no_mangle]
pub unsafe extern "C" fn quoin_demo_free(demo: *mut Demo) {
    if !demo.is_null() {
        drop(Box::from_raw(demo));
    }
}

#[no_mangle]
pub extern "C" fn quoin_demo_key(
    demo: *mut Demo,
    code: u32,
    modifiers: u32,
    down: u32,
    external: u32,
) {
    if demo.is_null() {
        return;
    }
    let demo = unsafe { &mut *demo };
    demo.last_code = code;
    demo.last_modifiers = modifiers | if external != 0 { 0x80 } else { 0 };
    demo.last_down = down != 0;
}

pub struct Session {
    guest: Option<quoin::session::Guest>,
    shared: Arc<quoin::session::Shared>,
    /// The window's sound card, when the sound switch was on. The guest's mixer renders into the
    /// shared PCM ring whether or not this is present.
    audio: Option<quoin_host_audio::Output>,
}

unsafe fn report(error_out: *mut *mut c_char, message: String) {
    if error_out.is_null() {
        return;
    }
    if let Ok(text) = CString::new(message) {
        *error_out = text.into_raw();
    }
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_new(
    path_utf8: *const c_char,
    width: u32,
    height: u32,
    sound: u32,
    decoder: u32,
    device_utf8: *const c_char,
    color_depth: u32,
    radio: *const quoin::runtime::wifi::QuoinRadioHost,
    soundfont_utf8: *const c_char,
    fonts_json: *const c_char,
    platform_utf8: *const c_char,
    carrier_utf8: *const c_char,
    auth_utf8: *const c_char,
    premium_utf8: *const c_char,
    lib_utf8: *const c_char,
    error_out: *mut *mut c_char,
) -> *mut Session {
    if !error_out.is_null() {
        *error_out = std::ptr::null_mut();
    }
    if path_utf8.is_null() {
        report(error_out, "no pack path was given".into());
        return std::ptr::null_mut();
    }
    let path = CStr::from_ptr(path_utf8)
        .to_string_lossy()
        .into_owned();
    let wide = width.clamp(40, 1024) as u16;
    let high = height.clamp(40, 1024) as u16;

    let sound_enabled = sound != 0;
    let built = catch_unwind(AssertUnwindSafe(
        || -> Result<quoin::session::Guest, String> {
            let entry = quoin::library::Entry {
                title: String::new(),
                app_name: None,
                vendor: None,
                version: None,
                build: String::new(),
                mod_path: PathBuf::from(&path),
                screen: Some((wide, high)),
                icon: None,
                // Read rather than assumed: an entry built here never went through the listing, and a
                // `None` written by hand would be this host calling a game a library.
                applet: quoin::library::applet_class_of(Path::new(&path)),
            };
            // A device file the window offers wins over the built-in handset; the pack's own
            // resolution still wins over the file's screen size.
            let mut device = if device_utf8.is_null() {
                None
            } else {
                let device_path = CStr::from_ptr(device_utf8)
                    .to_string_lossy()
                    .into_owned();
                Some(read_device_profile(Path::new(&device_path))?)
            };
            // The depth is the window's answer, not the profile's: it is the number the firmware
            // reports, not the frame's format, so nothing about the window's own surface changes.
            if color_depth != 0 {
                let mut profile = device
                    .take()
                    .unwrap_or_else(quoin::device::DeviceProfile::standard);
                profile.color_depth = color_depth as u16;
                device = Some(profile);
            }
            let platform = if platform_utf8.is_null() {
                None
            } else {
                Some(CStr::from_ptr(platform_utf8).to_string_lossy().into_owned())
            };
            let carrier = if carrier_utf8.is_null() {
                None
            } else {
                Some(CStr::from_ptr(carrier_utf8).to_string_lossy().into_owned())
            };
            // Paid content: the title a profile's allowlist is keyed by is the pack's own file
            // name, which is the rule `quoin --auth-profile` uses when `--app-id` is not given.
            let auth = if auth_utf8.is_null() {
                None
            } else {
                let file = CStr::from_ptr(auth_utf8).to_string_lossy().into_owned();
                if file.is_empty() {
                    None
                } else {
                    Some(quoin::auth::Profile::read(Path::new(&file))?)
                }
            };
            let mut rt = quoin::library::boot_at_with_spec_with(
                &entry,
                Some((wide, high)),
                device.as_ref(),
                platform.as_deref(),
                carrier.as_deref(),
                |rt| install_fonts(rt, fonts_json).map(|_| ()),
            )?;
            // The faces the window chose are host state: they are installed before the module loads,
            // so a pack that draws during `AEEMod_Load` already sees them. Whatever the selection
            // left alone goes to the machine's own font, exactly as `--font` does.
            let profile_given = auth.is_some();
            if let Some(profile) = auth {
                let app_id = Path::new(&path)
                    .file_stem()
                    .and_then(|stem| stem.to_str())
                    .unwrap_or("unknown")
                    .to_string();
                // Keep the authorization decision without subscriber or application identifiers.
                eprintln!(
                    "auth: default={} -> {}",
                    profile.default.name(),
                    profile.decision_for(&app_id).name()
                );
                rt.set_authorization(profile, app_id);
            }
            // The window's per-title answer for a title that asks for iPremium with no profile to
            // name: the host answers the class from its own provider and grants it. A profile wins
            // when both were given, because a profile is the more specific statement.
            if !profile_given && !premium_utf8.is_null() {
                let mode = CStr::from_ptr(premium_utf8).to_string_lossy().into_owned();
                if mode == "builtin" {
                    let app_id = Path::new(&path)
                        .file_stem()
                        .and_then(|stem| stem.to_str())
                        .unwrap_or("unknown")
                        .to_string();
                    rt.set_builtin_premium(app_id);
                }
            }
            // One library image to load before the pack boots — the middleware a person picked, the
            // 3D library a title needs. Read here rather than inside the core so the failure names
            // the file the window chose.
            if !lib_utf8.is_null() {
                let library = CStr::from_ptr(lib_utf8).to_string_lossy().into_owned();
                if !library.is_empty() {
                    let image = std::fs::read(&library)
                        .map_err(|e| format!("{library}: {e}"))?;
                    rt.load_library_from(Path::new(&library), &image, false)?;
                }
            }
            // The platform's radios, when the manager filled the struct: Wi-Fi profiles and
            // counters are answered from it, and a null pointer keeps the "no radio" machine.
            if !radio.is_null() {
                // SAFETY: the manager owns the struct for the length of the session and passes a
                // pointer to storage that outlives this call.
                rt.radio = Box::new(quoin::runtime::wifi::CRadio::new(std::ptr::read(radio)));
            }
            // The window's sound switch: a silent run still answers every ISoundPlayer call,
            // it just never opens the machine's audio device.
            // Three cases: off, the built-in tables, or the bank the player picked.
            let sound = if sound == 0 {
                quoin::session::Sound::Silent
            } else if soundfont_utf8.is_null() {
                quoin::session::Sound::named(None)
            } else {
                let bank = CStr::from_ptr(soundfont_utf8)
                    .to_string_lossy()
                    .into_owned();
                quoin::session::Sound::File(PathBuf::from(bank))
            };
            // The decoder the window picked. A build without `ffmpeg`/`vgmstream` falls back to
            // the Rust one, which is also what the settings row greys out.
            let backend = match decoder {
                1 => quoin::audio::AudioBackend::Ffmpeg,
                2 => quoin::audio::AudioBackend::Vgmstream,
                _ => quoin::audio::AudioBackend::Rust,
            };
            let backend = if backend.available() {
                backend
            } else {
                quoin::audio::AudioBackend::Rust
            };
            let sample_rate = if sound_enabled {
                quoin_host_audio::default_rate().unwrap_or(quoin::session::AUDIO_RATE)
            } else {
                quoin::session::AUDIO_RATE
            };
            let prefill = if sound_enabled {
                quoin_host_audio::latency_frames(sample_rate).unwrap_or(sample_rate / 10)
            } else {
                sample_rate / 10
            };
            Ok(quoin::session::Guest::start_with_latency(
                rt,
                sound,
                backend,
                None,
                quoin::screen::Format::Rgba8888,
                sample_rate,
                prefill,
            ))
        },
    ));

    match built {
        Ok(Ok(guest)) => {
            let shared = guest.shared.clone();
            let audio = if sound_enabled {
                match quoin_host_audio::open_shared(Arc::clone(&shared)) {
                    Ok(output) => Some(output),
                    Err(_) => {
                        eprintln!("no sound: audio initialization failed");
                        None
                    }
                }
            } else {
                None
            };
            Box::into_raw(Box::new(Session {
                guest: Some(guest),
                shared,
                audio,
            }))
        }
        Ok(Err(error)) => {
            report(error_out, error);
            std::ptr::null_mut()
        }
        Err(_) => {
            report(error_out, "the session panicked while starting".into());
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_free(session: *mut Session) {
    if session.is_null() {
        return;
    }
    let mut boxed = Box::from_raw(session);
    // Stop the device before the machine: its thread pulls from the ring the guest thread fills.
    boxed.audio.take();
    if let Some(guest) = boxed.guest.take() {
        let finished = guest.finish();
        #[cfg(debug_assertions)]
        match diagnostics::save(&finished.rt, &format!("{:?}", finished.why), finished.error.as_deref()) {
            Ok(path) => eprintln!("Debug report saved: {}", path.display()),
            Err(error) => eprintln!("Debug report could not be saved: {error}"),
        }
        #[cfg(not(debug_assertions))]
        let _ = finished;
    }
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_stop(session: *mut Session) {
    if !session.is_null() {
        (*session).shared.cancel();
    }
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_pause(session: *mut Session, paused: u32) {
    if !session.is_null() {
        (*session).shared.set_paused(paused != 0);
    }
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_copy_frame(
    session: *mut Session,
    dst: *mut u8,
    cap: usize,
    info: *mut QuoinFrameInfo,
) -> usize {
    if session.is_null() {
        return 0;
    }
    let Some(frame) = (*session).shared.take_frame() else {
        return 0;
    };
    let need = frame.pixels.len();
    if !info.is_null() {
        *info = QuoinFrameInfo {
            width: frame.width,
            height: frame.height,
            presentations: frame.presentations,
            format: 0,
        };
    }
    if dst.is_null() || cap < need {
        return need;
    }
    std::ptr::copy_nonoverlapping(frame.pixels.as_ptr(), dst, need);
    need
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_press(
    session: *mut Session,
    code: u32,
    modifiers: u32,
    external: u32,
) {
    if session.is_null() {
        return;
    }
    let dwp = modifiers | if external != 0 { 0x80 } else { 0 };
    (*session).shared.press_with(code, dwp);
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_release(
    session: *mut Session,
    code: u32,
    modifiers: u32,
    external: u32,
) {
    if session.is_null() {
        return;
    }
    let dwp = modifiers | if external != 0 { 0x80 } else { 0 };
    (*session).shared.release_with(code, dwp);
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_repeat(
    session: *mut Session,
    code: u32,
    modifiers: u32,
    external: u32,
) {
    if session.is_null() {
        return;
    }
    let dwp = modifiers | if external != 0 { 0x80 } else { 0 };
    (*session).shared.repeat_with(code, dwp);
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_char(
    session: *mut Session,
    character: u32,
    modifiers: u32,
    external: u32,
) {
    if session.is_null() {
        return;
    }
    let dwp = modifiers | if external != 0 { 0x80 } else { 0 };
    (*session).shared.character(character, dwp);
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_update_char(
    session: *mut Session,
    character: u32,
    modifiers: u32,
    external: u32,
) {
    if session.is_null() {
        return;
    }
    let dwp = modifiers | if external != 0 { 0x80 } else { 0 };
    (*session).shared.update_character(character, dwp);
}

/// One pointer contact, at a screen position in guest pixels.
///
/// The event is `quoin_pointer_code`'s answer, not a number the window carries: a handset's pointer
/// events are `EVT_POINTER_*` values from the ABI, and a literal in the front end is a second copy of
/// that table waiting to drift.
#[no_mangle]
pub unsafe extern "C" fn quoin_session_contact(
    session: *mut Session,
    event: u32,
    x: i32,
    y: i32,
) {
    if session.is_null() || event == 0 {
        return;
    }
    (*session).shared.contact(event, x, y);
}

/// The documented pointer event for a short name: `"down"`, `"move"` or `"up"`.
///
/// Zero for anything else. A caller that gets zero must not guess: sending a pointer event with the
/// wrong code hands the applet a payload it was not waiting for.
#[no_mangle]
pub extern "C" fn quoin_pointer_code(name_utf8: *const c_char) -> u32 {
    if name_utf8.is_null() {
        return 0;
    }
    let name = unsafe { CStr::from_ptr(name_utf8) }
        .to_string_lossy()
        .into_owned();
    catch_unwind(AssertUnwindSafe(|| match name.as_str() {
        "down" => quoin::abi::generated::EVT_POINTER_DOWN,
        "move" => quoin::abi::generated::EVT_POINTER_MOVE,
        "up" => quoin::abi::generated::EVT_POINTER_UP,
        _ => 0,
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_running(session: *mut Session) -> u32 {
    if session.is_null() {
        return 0;
    }
    u32::from(
        (*session).shared.status().why == quoin::session::End::Running,
    )
}

#[no_mangle]
pub unsafe extern "C" fn quoin_session_error(session: *mut Session) -> *mut c_char {
    if session.is_null() {
        return std::ptr::null_mut();
    }
    let text = (*session).shared.status().ended.unwrap_or_default();
    CString::new(text).map(CString::into_raw).unwrap_or_else(|_| {
        CString::new("").unwrap().into_raw()
    })
}

/// Fill `dst` with the current frame. Returns the number of bytes the frame
/// needs; when that exceeds `cap`, nothing was written.
#[no_mangle]
pub unsafe extern "C" fn quoin_demo_copy_frame(
    demo: *mut Demo,
    dst: *mut u8,
    cap: usize,
    info: *mut QuoinFrameInfo,
) -> usize {
    if demo.is_null() {
        return 0;
    }
    let demo = &mut *demo;
    let need = demo.width as usize * demo.height as usize * 4;
    if !info.is_null() {
        *info = QuoinFrameInfo {
            width: demo.width,
            height: demo.height,
            presentations: demo.presentations.wrapping_add(1),
            format: 0,
        };
    }
    if dst.is_null() || cap < need {
        return need;
    }
    let frame = std::slice::from_raw_parts_mut(dst, need);
    paint(demo, frame);
    need
}

fn paint(demo: &mut Demo, frame: &mut [u8]) {
    const BARS: [[u8; 3]; 8] = [
        [255, 255, 255],
        [255, 255, 0],
        [0, 255, 255],
        [0, 255, 0],
        [255, 0, 255],
        [255, 0, 0],
        [0, 0, 255],
        [16, 16, 16],
    ];
    let width = demo.width as usize;
    let height = demo.height as usize;
    let now = demo.start.elapsed().as_millis() as usize;
    let bars_high = (height / 3).max(1);

    for y in 0..height {
        for x in 0..width {
            let at = (y * width + x) * 4;
            let (r, g, b) = if y < bars_high {
                let bar = BARS[(x * BARS.len() / width.max(1)).min(BARS.len() - 1)];
                (bar[0], bar[1], bar[2])
            } else {
                let value = (y * 255 / height.max(1)) as u8;
                (value / 4, value / 3, value / 2)
            };
            frame[at] = r;
            frame[at + 1] = g;
            frame[at + 2] = b;
            frame[at + 3] = 255;
        }
    }

    let box_width = (width / 8).max(8);
    let box_height = (height / 8).max(8);
    let travel = width.saturating_sub(box_width).max(1);
    let left = (now / 4) % travel;
    let top = height / 2 - box_height / 2;
    for y in top..(top + box_height).min(height) {
        for x in left..(left + box_width).min(width) {
            let at = (y * width + x) * 4;
            frame[at..at + 4].copy_from_slice(&[255, 220, 80, 255]);
        }
    }

    let scan = (now / 2) % height.max(1);
    for x in 0..width {
        let at = (scan * width + x) * 4;
        frame[at..at + 4].copy_from_slice(&[255, 255, 255, 255]);
    }

    if demo.last_down && height > 0 {
        let color = [
            (demo.last_code & 0xff) as u8,
            ((demo.last_code >> 8) & 0xff) as u8,
            ((demo.last_code >> 16) & 0xff) as u8,
            255,
        ];
        let top = height.saturating_sub(6);
        for y in top..height {
            for x in 0..width {
                let at = (y * width + x) * 4;
                frame[at..at + 4].copy_from_slice(&color);
            }
        }
    }

    if demo.last_modifiers != 0 && height >= 3 {
        let color = [
            (demo.last_modifiers & 0xff) as u8,
            ((demo.last_modifiers >> 8) & 0xff) as u8,
            ((demo.last_modifiers >> 16) & 0xff) as u8,
            255,
        ];
        for y in 0..3 {
            for x in 0..width {
                let at = (y * width + x) * 4;
                frame[at..at + 4].copy_from_slice(&color);
            }
        }
    }

    demo.presentations = demo.presentations.wrapping_add(1);
}
