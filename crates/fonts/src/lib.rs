//! QuoinUI-owned regional font resources and host font discovery.
//! Assets live only in QuoinUI/assets/fonts/quoin. The core receives parsed faces through its
//! resource-free font installation API. Explicit designators always remain the caller's choice.

use quoin::abi::generated as g;
use quoin::bbf;
use quoin::encoding::TextEncoding;
use quoin::font::Face;
use quoin::makebbf;
use quoin::runtime::Runtime;
use quoin::systemfont::install_derived;
pub mod discovery;

static FONT_FILE: std::sync::Mutex<Option<String>> = std::sync::Mutex::new(None);
pub fn set_font_file(path: &str) { if let Ok(mut slot) = FONT_FILE.lock() { *slot = Some(path.to_owned()); } }
pub fn clear_font_file() { if let Ok(mut slot) = FONT_FILE.lock() { *slot = None; } }
pub fn font_file() -> Option<String> { FONT_FILE.lock().ok().and_then(|slot| slot.clone()) }
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// A forced regional face requested by a front end; `None` follows the device encoding.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Region {
    English,
    Chinese,
    Japanese,
    Korean,
}

/// The cell height a standard profile starts with for `AEE_FONT_NORMAL`.
///
/// [`DeviceProfile::font_normal`](quoin::device::DeviceProfile::font_normal) carries the value a
/// run actually uses; this is the default a standard handset names and what the sample set was laid
/// out against.
pub const SIZE: u16 = 16;

/// The default cell height for `AEE_FONT_LARGE`, for the same reason. The built-in grid magnifies,
/// but a BBF cell cannot: the designator's face has to be drawn at its own size.
pub const LARGE_SIZE: u16 = 32;

/// Bumped whenever the encoder changes what a cached face means. It is part of the cache key, so a
/// face made by an older encoder is never read back as if it were this one's.
const CACHE_VERSION: u32 = 2;

/// Install a face under every system designator the caller did not name itself.
///
/// `keep` is the designators an explicit `--font`/`--font-bold`/`--font-large` already filled;
/// those are the caller's choice and are left alone. The three italic designators are answered
/// with the upright face they name, because this host has no slanted cut; the bold designator is
/// the normal face thickened one column, or the person's own bold face when they named one. A
/// designator that stays [`Face::Builtin`] because no font could be read draws boxes for wide code
/// units, and the run says so once rather than leaving a screenshot to explain it.
pub fn install(rt: &mut Runtime, keep: &[u32]) {
    install_with_region(rt, keep, None);
}

pub fn install_with_region(rt: &mut Runtime, keep: &[u32], region: Option<Region>) {
    let wanted = [
        g::AEE_FONT_NORMAL,
        g::AEE_FONT_BOLD,
        g::AEE_FONT_LARGE,
        g::AEE_FONT_ITALIC,
        g::AEE_FONT_LARGE_ITALIC,
        g::AEE_FONT_BOLD_ITALIC,
    ];
    let missing: Vec<u32> = wanted
        .iter()
        .copied()
        .filter(|id| !keep.contains(id))
        .collect();
    if missing.is_empty() && rt.font_class_px.is_empty() && rt.font_advance_px.is_none() {
        return;
    }
    // The italic designators are copies of the upright face and need no source font. When every
    // base designator is already installed — a person's `--font`, `--font-bold`, `--font-large` —
    // this is the whole job.
    let needs_source = missing.iter().any(|id| {
        matches!(
            *id,
            g::AEE_FONT_NORMAL | g::AEE_FONT_BOLD | g::AEE_FONT_LARGE
        )
    }) || !rt.font_class_px.is_empty()
        || rt.font_advance_px.is_some();
    // A caller-named advance narrows every face this install produces, bitmap and step together.
    // It is read once: the closure runs while the display and the class table are being written,
    // and a borrow of `rt` held across those writes would not compile for good reason.
    let advance_px = rt.font_advance_px;
    let condense = |face: Arc<bbf::Bbf>| -> Arc<bbf::Bbf> {
        match advance_px {
            Some(px) => face.condensed(px).map(Arc::new).unwrap_or(face),
            None => face,
        }
    };
    if !needs_source {
        install_derived(rt, &missing);
        return;
    }
    if crate::font_file().is_none() && install_bundled_region(rt, &missing, region) {
        return;
    }
    let wants_large = missing
        .iter()
        .any(|id| matches!(*id, g::AEE_FONT_LARGE | g::AEE_FONT_LARGE_ITALIC));
    let mut why = Vec::new();
    // A candidate that carries Latin only rasterizes into a perfectly readable face and then
    // answers every ideograph with the undefined glyph. That is the failure this module exists
    // to prevent, so the source face is asked before the rasterizer is paid for: one lookup for
    // a Han or a kana code point is enough to tell a CJK face from a Latin one.
    let mut latin_only = 0usize;
    let mut first_latin_only: Option<String> = None;
    for path in crate::discovery::cjk_font_candidates() {
        if !Path::new(&path).is_file() {
            continue;
        }
        let data = match std::fs::read(&path) {
            Ok(data) => data,
            Err(error) => {
                why.push(format!("{path}: {error}"));
                continue;
            }
        };
        if !source_has_wide_scripts(&data) {
            latin_only += 1;
            first_latin_only.get_or_insert(path.clone());
            continue;
        }
        let normal_size = rt.device.font_normal;
        let normal = match wide_face_from(&path, &data, normal_size).map(&condense) {
            Ok(face) => face,
            Err(error) => {
                why.push(error);
                continue;
            }
        };
        if !face_has_wide_scripts(&normal) {
            why.push(format!("{path}: the rasterized face has no CJK glyph"));
            continue;
        }
        let large_size = rt.device.font_large;
        let large = if wants_large {
            match wide_face_from(&path, &data, large_size).map(&condense) {
                Ok(face) => face,
                Err(error) => {
                    rt.display.note(format!(
                        "no {large_size}-pixel large face ({error}); AEE_FONT_LARGE uses the \
                         {normal_size}-pixel face"
                    ));
                    Arc::clone(&normal)
                }
            }
        } else {
            Arc::clone(&normal)
        };
        if missing.contains(&g::AEE_FONT_NORMAL) {
            rt.display
                .install_face(g::AEE_FONT_NORMAL, Face::Bbf(Arc::clone(&normal)));
        }
        if missing.contains(&g::AEE_FONT_LARGE) {
            rt.display
                .install_face(g::AEE_FONT_LARGE, Face::Bbf(Arc::clone(&large)));
        }
        // The installed normal face is the one an italic designator copies; the bold designator is
        // the normal face one column wider unless the person supplied a bold face of their own.
        if missing.contains(&g::AEE_FONT_BOLD) {
            let base = rt
                .display
                .face(g::AEE_FONT_NORMAL)
                .unwrap_or(Face::Bbf(Arc::clone(&normal)));
            rt.display.install_face(g::AEE_FONT_BOLD, base.emboldened());
        }
        install_derived(rt, &missing);
        // A caller may name a cell for any of the eleven BREWFONTS classes. The normal cell is
        // reused; every other size is rasterized from the same source. A size that cannot be drawn
        // leaves the class on its `FONT_FACES` row rather than being answered with a smaller face.
        let class_px: Vec<(u32, u16)> = rt
            .font_class_px
            .iter()
            .map(|(cls, px)| (*cls, *px))
            .collect();
        for (cls, px) in class_px {
            if px == 0 {
                continue;
            }
            let face = if px == normal_size {
                Some(Arc::clone(&normal))
            } else {
                wide_face_from(&path, &data, px)
                    .ok()
                    .filter(|face| face_has_wide_scripts(face))
                    .map(&condense)
            };
            match face {
                Some(face) => {
                    rt.font_class_faces.insert(cls, Face::Bbf(face));
                }
                None => rt.display.note(format!(
                    "no {px}-pixel face for font class {cls:#010x}; its row uses the nearest \
                     designator"
                )),
            }
        }
        // The carrier's family names a cell per class. A size the designator faces already have is
        // reused; the rest are rasterized. A size the source cannot draw is left to the
        // nearest-designator rows in `FONT_FACES`.
        let sized_face = |size: u16| -> Option<Arc<bbf::Bbf>> {
            if normal_size == size {
                return Some(Arc::clone(&normal));
            }
            if wants_large && large_size == size {
                return Some(Arc::clone(&large));
            }
            wide_face_from(&path, &data, size)
                .ok()
                .filter(|face| face_has_wide_scripts(face))
                .map(&condense)
        };
        let face12 = sized_face(12);
        let face16 = sized_face(16);
        let face24 = sized_face(24);
        let face32 = sized_face(32);
        let bold_face = |face: &Arc<bbf::Bbf>| Face::Bbf(Arc::new(face.emboldened()));
        let mut attach = |cls: u32, face: Option<&Arc<bbf::Bbf>>, bold: bool| {
            if let Some(face) = face {
                let face = if bold {
                    bold_face(face)
                } else {
                    Face::Bbf(Arc::clone(face))
                };
                rt.font_class_faces.insert(cls, face);
            }
        };
        attach(g::KDDI_FONT_FIXED12X12, face12.as_ref(), false);
        attach(g::KDDI_FONT_FIXED12X12B, face12.as_ref(), true);
        attach(g::KDDI_FONT_FIXED16X16, face16.as_ref(), false);
        attach(g::KDDI_FONT_FIXED16X16B, face16.as_ref(), true);
        attach(g::KDDI_FONT_FIXED24X24B, face24.as_ref(), true);
        attach(g::KDDI_FONT_FIXED32X32, face32.as_ref(), false);
        attach(g::KDDI_FONT_FIXED32X32B, face32.as_ref(), true);
        return;
    }
    if latin_only > 0 {
        why.push(format!(
            "{latin_only} candidate face(s) carry no CJK glyph (first: {})",
            first_latin_only.as_deref().unwrap_or("?")
        ));
    }
    // Whatever the person installed can still answer the italic copies even when no CJK source
    // was found.
    install_derived(rt, &missing);
    rt.display.note(format!(
        "no CJK face: {}; text outside the built-in 5x8 grid will draw as boxes",
        if why.is_empty() {
            "no candidate font file exists".to_string()
        } else {
            why.join("; ")
        }
    ));
}

/// Unicode-keyed regional BBFs; parsing is shared across sessions and needs no runtime filesystem.
fn bundled_face(
    size: u16,
    encoding: TextEncoding,
    forced_region: Option<Region>,
) -> Option<Arc<bbf::Bbf>> {
    use std::sync::OnceLock;
    static FACES: [OnceLock<Arc<bbf::Bbf>>; 16] = [const { OnceLock::new() }; 16];
    let locale = match forced_region {
        Some(Region::English) => "en",
        Some(Region::Chinese) => "zh",
        Some(Region::Japanese) => "ja",
        Some(Region::Korean) => "ko",
        None => match encoding {
            TextEncoding::Sjis => "ja",
            TextEncoding::EucKr => "ko",
            TextEncoding::Gbk => "zh",
            TextEncoding::Latin1 | TextEncoding::Hebrew => "en",
            TextEncoding::Unicode | TextEncoding::Utf8 => "zh",
        },
    };
    if ![12, 16, 24, 32].contains(&size) {
        use std::collections::HashMap;
        use std::sync::Mutex;
        type Scaled = HashMap<(String, u16), Arc<bbf::Bbf>>;
        static SCALED: OnceLock<Mutex<Scaled>> = OnceLock::new();
        if !(4..=128).contains(&size) { return None; }
        let key = (locale.to_string(), size);
        let mut cache = SCALED.get_or_init(|| Mutex::new(HashMap::new())).lock().unwrap();
        if let Some(face) = cache.get(&key) { return Some(Arc::clone(face)); }
        let face = Arc::new(bundled_face(32, encoding, forced_region)?.resized(size)?);
        if cache.len() >= 8 { cache.clear(); }
        cache.insert(key, Arc::clone(&face));
        return Some(face);
    }
    let size_index = match size {
        12 => 0,
        16 => 1,
        24 => 2,
        32 => 3,
        _ => return None,
    };
    let locale_index = match locale {
        "en" => 0,
        "zh" => 1,
        "ja" => 2,
        "ko" => 3,
        _ => unreachable!(),
    };
    let index = locale_index * 4 + size_index;
    let bytes: &[u8] = match (locale, size) {
        ("en", 12) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/en/quoin-en-12.bbf")),
        ("en", 16) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/en/quoin-en-16.bbf")),
        ("en", 24) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/en/quoin-en-24.bbf")),
        ("en", 32) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/en/quoin-en-32.bbf")),
        ("zh", 12) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/zh/quoin-zh-12.bbf")),
        ("zh", 16) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/zh/quoin-zh-16.bbf")),
        ("zh", 24) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/zh/quoin-zh-24.bbf")),
        ("zh", 32) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/zh/quoin-zh-32.bbf")),
        ("ja", 12) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ja/quoin-ja-12.bbf")),
        ("ja", 16) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ja/quoin-ja-16.bbf")),
        ("ja", 24) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ja/quoin-ja-24.bbf")),
        ("ja", 32) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ja/quoin-ja-32.bbf")),
        ("ko", 12) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ko/quoin-ko-12.bbf")),
        ("ko", 16) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ko/quoin-ko-16.bbf")),
        ("ko", 24) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ko/quoin-ko-24.bbf")),
        ("ko", 32) => include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/fonts/quoin/ko/quoin-ko-32.bbf")),
        _ => return None,
    };
    Some(Arc::clone(FACES[index].get_or_init(|| {
        Arc::new(bbf::Bbf::parse(bytes).expect("validated embedded regional BBF"))
    })))
}

#[cfg(test)]
fn install_bundled(rt: &mut Runtime, missing: &[u32]) -> bool {
    install_bundled_region(rt, missing, None)
}

fn install_bundled_region(rt: &mut Runtime, missing: &[u32], region: Option<Region>) -> bool {
    let encoding = TextEncoding::of(u32::from(rt.device.encoding));
    quoin::systemfont::install_from_provider(rt, missing, |size| bundled_face(size, encoding, region))
}

/// Whether a source face can draw a script a CJK pack writes in.
///
/// One Han and one kana code point are the whole test on purpose: a face that names neither is a
/// Latin face, and a face that names either is a candidate this host can draw with. Asking for
/// the full repertoire would reject a Chinese-only or a Japanese-only face, and both are useful
/// on the packs that carry them.
fn source_has_wide_scripts(data: &[u8]) -> bool {
    let Ok(face) = ttf_parser::Face::parse(data, 0) else {
        return false;
    };
    [0x4E2Du16, 0x3042].iter().any(|code| {
        face.glyph_index(char::from_u32(u32::from(*code)).unwrap())
            .is_some()
    })
}

/// The same question asked of the rasterized face, as a backstop: a source that passes the
/// test above but whose `--range`/`half_widths` options dropped the wide cells must not be
/// installed as if it covered them.
fn face_has_wide_scripts(face: &bbf::Bbf) -> bool {
    [0x4E2Du16, 0x3042]
        .iter()
        .any(|code| face.glyph_index(*code).is_some())
}

/// The face for one font file at one cell height, from the cache when this machine has already
/// rasterized it.
pub fn wide_face(path: &str, size: u16) -> Result<Arc<bbf::Bbf>, String> {
    let data = std::fs::read(path).map_err(|e| format!("{path}: {e}"))?;
    wide_face_from(path, &data, size)
}

/// The same, for a file the caller has already read — the install loop asks the bytes one
/// question before it pays for a rasterization.
fn wide_face_from(path: &str, data: &[u8], size: u16) -> Result<Arc<bbf::Bbf>, String> {
    let cache = cache_file(path, data, size);
    if let Some(file) = cache.as_deref() {
        if let Ok(bytes) = std::fs::read(file) {
            if let Ok(face) =
                bbf::Bbf::parse(&bytes).map(|face| face.with_key_space(bbf::KeySpace::Unicode))
            {
                return Ok(Arc::new(face));
            }
        }
    }
    // A 16-pixel CJK face is drawn with ~0.4-pixel horizontal strokes (a Song face's design),
    // which a 50% coverage cut erases; 96 keeps them while a thick face like YaHei stays clean.
    // At 32 pixels the same stroke is twice as tall, so 64 — which a Song face needs to keep its
    // bars — is comfortable rather than bold.
    let threshold = if size >= LARGE_SIZE { 64 } else { 96 };
    let options = makebbf::Options {
        size,
        threshold,
        ..makebbf::Options::default()
    };
    let (bytes, _report) = makebbf::from_ttf(data, &options)?;
    if let Some(file) = cache {
        if let Some(dir) = file.parent() {
            let _ = std::fs::create_dir_all(dir);
        }
        // Best effort: a cache that cannot be written costs the next start a rasterization, and
        // that is not a reason to have no face now.
        let _ = std::fs::write(file, &bytes);
    }
    bbf::Bbf::parse(&bytes)
        .map(|face| Arc::new(face.with_key_space(bbf::KeySpace::Unicode)))
        .map_err(|e| format!("{path}: {e}"))
}

/// Where this font's rasterized face lives, keyed by everything that would change it.
fn cache_file(path: &str, data: &[u8], size: u16) -> Option<PathBuf> {
    use std::hash::{Hash, Hasher};
    let dir = quoin::platform::data::program_data_dir()?.join("fonts");
    let mut hasher = std::collections::hash_map::DefaultHasher::new();
    path.hash(&mut hasher);
    data.len().hash(&mut hasher);
    std::fs::metadata(path)
        .and_then(|meta| meta.modified())
        .ok()
        .hash(&mut hasher);
    size.hash(&mut hasher);
    CACHE_VERSION.hash(&mut hasher);
    Some(dir.join(format!("cjk-{:016x}.bbf", hasher.finish())))
}

#[cfg(test)]
#[path = "tests.rs"]
mod tests;
