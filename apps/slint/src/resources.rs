//! User-selected guest resources, copied into the application's private storage.
use std::{
    fs,
    io::Read,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc,
    },
    time::{SystemTime, UNIX_EPOCH},
};

const MIB: u64 = 1024 * 1024;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Font,
    Bank,
}
impl Kind {
    pub fn from_index(index: i32) -> Self {
        if index == 1 {
            Self::Bank
        } else {
            Self::Font
        }
    }
    fn dir(self) -> &'static str {
        if self == Self::Font {
            "fonts"
        } else {
            "soundbanks"
        }
    }
    pub fn accepts(self, ext: &str) -> bool {
        match self {
            Self::Font => matches!(ext, "bbf" | "ttf" | "otf" | "ttc"),
            Self::Bank => ext == "sf2",
        }
    }
    fn limit(self) -> u64 {
        if self == Self::Font {
            32 * MIB
        } else {
            128 * MIB
        }
    }
}
#[derive(Clone, Debug)]
pub struct Resource {
    pub id: String,
    pub name: String,
    pub bytes: u64,
}
#[derive(Clone, Debug, Default)]
pub struct Catalog {
    pub fonts: Vec<Resource>,
    pub banks: Vec<Resource>,
}
impl Catalog {
    pub fn list(&self, kind: Kind) -> &[Resource] {
        if kind == Kind::Font {
            &self.fonts
        } else {
            &self.banks
        }
    }
}

fn valid_id(kind: Kind, id: &str) -> bool {
    id.len() <= 100
        && !id.is_empty()
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'.')
        && !id.starts_with('.')
        && id.matches('.').count() == 1
        && Path::new(id)
            .extension()
            .and_then(|e| e.to_str())
            .is_some_and(|e| kind.accepts(e))
}
pub fn path(root: &Path, kind: Kind, id: &str) -> Option<PathBuf> {
    if !valid_id(kind, id) {
        return None;
    }
    let dir = root.join("resources").join(kind.dir());
    let path = dir.join(id);
    if !dir
        .canonicalize()
        .ok()?
        .starts_with(root.canonicalize().ok()?)
    {
        return None;
    }
    if fs::symlink_metadata(&dir).ok()?.file_type().is_symlink()
        || !fs::symlink_metadata(&path).ok()?.file_type().is_file()
    {
        return None;
    }
    Some(path)
}
pub fn scan(root: &Path) -> Catalog {
    let list = |kind: Kind| {
        let dir = root.join("resources").join(kind.dir());
        let mut items = Vec::new();
        if let Ok(files) = fs::read_dir(&dir) {
            for file in files.flatten() {
                let id = file.file_name().to_string_lossy().into_owned();
                let Some(path) = path(root, kind, &id) else {
                    continue;
                };
                let Ok(meta) = fs::metadata(&path) else {
                    continue;
                };
                if meta.len() == 0 || meta.len() > kind.limit() {
                    continue;
                }
                let name = fs::File::open(path.with_extension("name"))
                    .ok()
                    .and_then(|f| {
                        let mut s = String::new();
                        f.take(1024).read_to_string(&mut s).ok()?;
                        Some(s)
                    })
                    .unwrap_or_else(|| id.clone());
                items.push(Resource {
                    id,
                    name: display_name(&name),
                    bytes: meta.len(),
                });
            }
        }
        items.sort_by(|a, b| {
            a.name
                .to_lowercase()
                .cmp(&b.name.to_lowercase())
                .then(a.id.cmp(&b.id))
        });
        items.truncate(32);
        items
    };
    Catalog {
        fonts: list(Kind::Font),
        banks: list(Kind::Bank),
    }
}
fn display_name(name: &str) -> String {
    name.chars()
        .filter(|c| !c.is_control() && !matches!(c, '/' | '\\'))
        .take(80)
        .collect::<String>()
        .trim()
        .to_owned()
}
fn read_bounded(path: &Path, limit: u64) -> Result<Vec<u8>, String> {
    let meta = fs::symlink_metadata(path).map_err(|e| e.to_string())?;
    if !meta.file_type().is_file() || meta.len() == 0 || meta.len() > limit {
        return Err("资源为空、超过大小限制或不是普通文件".into());
    }
    let mut data = Vec::new();
    fs::File::open(path)
        .map_err(|e| e.to_string())?
        .take(limit + 1)
        .read_to_end(&mut data)
        .map_err(|e| e.to_string())?;
    if data.len() as u64 > limit {
        return Err("资源超过大小限制".into());
    }
    Ok(data)
}
pub fn import(root: &Path, source: &Path, kind: Kind, name: &str) -> Result<Catalog, String> {
    let ext = source
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    if !kind.accepts(&ext) {
        return Err("请选择 BBF / TTF / OTF / TTC 字体或 SF2 声效库".into());
    }
    let data = read_bounded(source, kind.limit())?;
    match kind {
        Kind::Font if ext == "bbf" => {
            quoin::bbf::Bbf::parse(&data).map_err(|e| format!("BBF 无效: {e}"))?;
        }
        Kind::Font => {
            quoin::makebbf::from_ttf(&data, &quoin::makebbf::Options::default())
                .map_err(|e| format!("字体无效: {e}"))?;
        }
        Kind::Bank => {
            quoin::audio::sf2::parse(&data).map_err(|e| format!("SF2 无效: {e}"))?;
        }
    }
    let catalog = scan(root);
    let used: u64 = catalog
        .fonts
        .iter()
        .chain(&catalog.banks)
        .map(|r| r.bytes)
        .sum();
    if catalog.list(kind).len() >= 32 || used + data.len() as u64 > 256 * MIB {
        return Err("资源库已满（每类 32 项，总计 256 MiB）".into());
    }
    static NEXT: AtomicU64 = AtomicU64::new(0);
    let id = format!(
        "{}-{}.{}",
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos(),
        NEXT.fetch_add(1, Ordering::Relaxed),
        ext
    );
    let dir = root.join("resources").join(kind.dir());
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    if fs::symlink_metadata(&dir)
        .map_err(|e| e.to_string())?
        .file_type()
        .is_symlink()
    {
        return Err("资源目录不能是链接".into());
    }
    if !dir
        .canonicalize()
        .map_err(|e| e.to_string())?
        .starts_with(root.canonicalize().map_err(|e| e.to_string())?)
    {
        return Err("资源目录超出应用存储范围".into());
    }
    let target = dir.join(&id);
    let pending = target.with_extension("pending");
    let result = (|| {
        fs::write(&pending, &data).map_err(|e| e.to_string())?;
        fs::write(target.with_extension("name"), display_name(name)).map_err(|e| e.to_string())?;
        fs::rename(&pending, &target).map_err(|e| e.to_string())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&pending);
        let _ = fs::remove_file(target.with_extension("name"));
    }
    result?;
    Ok(scan(root))
}
pub fn remove(root: &Path, kind: Kind, id: &str) -> Result<Catalog, String> {
    let file = path(root, kind, id).ok_or("所选资源已不存在")?;
    fs::remove_file(&file).map_err(|e| e.to_string())?;
    let _ = fs::remove_file(file.with_extension("name"));
    Ok(scan(root))
}
pub fn install_font(
    rt: &mut quoin::runtime::Runtime,
    path: Option<&Path>,
    region: Option<quoin_ui_fonts::Region>,
) -> Result<(), String> {
    let mut keep = Vec::new();
    if let Some(path) = path {
        let bytes = read_bounded(path, Kind::Font.limit())?;
        let mut face = if path.extension().is_some_and(|e| e == "bbf") {
            quoin::bbf::Bbf::parse(&bytes).map_err(|e| e.to_string())?
        } else {
            (*quoin_ui_fonts::wide_face(
                path.to_str().ok_or("字体路径无效")?,
                rt.device.font_normal,
            )?)
            .clone()
        };
        if let Some(px) = rt.font_advance_px {
            if let Some(narrow) = face.condensed(px) {
                face = narrow;
            }
        }
        let id = quoin::abi::generated::AEE_FONT_NORMAL;
        rt.display
            .install_face(id, quoin::font::Face::Bbf(Arc::new(face)));
        keep.push(id);
    }
    quoin_ui_fonts::install_with_region(rt, &keep, region);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn settings_cannot_escape_private_resource_storage() {
        for id in [
            "../x.bbf",
            "a/b.bbf",
            "C:x.sf2",
            "a.name",
            ".bbf",
            "a.bbf.exe",
        ] {
            assert!(!valid_id(Kind::Font, id));
        }
        assert!(valid_id(Kind::Font, "123-4.bbf"));
        assert!(valid_id(Kind::Bank, "123-4.sf2"));
    }
    #[test]
    fn display_names_are_bounded_and_remove_controls() {
        let name = display_name(&format!("\n private/\\{}\u{0000}", "字".repeat(200)));
        assert!(name.chars().count() <= 80);
        assert!(!name.contains(['\n', '/', '\\', '\0']));
    }
    #[test]
    fn font_import_survives_a_catalog_reload_and_removal_does_not_touch_the_source() {
        let root = std::env::temp_dir().join(format!(
            "quoin-resource-test-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&root).unwrap();
        let source = root.join("original.bbf");
        let bytes = include_bytes!("../../../assets/fonts/quoin/en/quoin-en-16.bbf");
        fs::write(&source, bytes).unwrap();
        let first = import(&root, &source, Kind::Font, "English.bbf").unwrap();
        assert_eq!(first.fonts.len(), 1);
        let id = &first.fonts[0].id;
        let reloaded = scan(&root);
        assert_eq!(reloaded.fonts[0].id, *id);
        let mut rt = quoin::runtime::Runtime::new();
        install_font(&mut rt, path(&root, Kind::Font, id).as_deref(), None).unwrap();
        assert!(rt
            .display
            .face(quoin::abi::generated::AEE_FONT_NORMAL)
            .is_some());
        assert!(remove(&root, Kind::Font, id).unwrap().fonts.is_empty());
        assert_eq!(fs::read(&source).unwrap(), bytes);
        fs::write(&source, b"bad").unwrap();
        assert!(import(&root, &source, Kind::Font, "bad.bbf").is_err());
        let sf2 = root.join("invalid.sf2");
        fs::write(&sf2, b"RIFFbad").unwrap();
        assert!(import(&root, &sf2, Kind::Bank, "bad.sf2").is_err());
        fs::remove_file(sf2).unwrap();
        fs::remove_file(source).unwrap();
        fs::remove_dir(root.join("resources/fonts")).unwrap();
        fs::remove_dir(root.join("resources")).unwrap();
        fs::remove_dir(root).unwrap();
    }
}
