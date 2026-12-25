//! A minimal ZIP reader and writer for sound-bank bundles.
//!
//! The window needs "export these banks as one file" and "import every bank in this file", and Qt
//! ships no archive API. Rather than link a compression library on the C++ side, the bridge does it
//! here: `flate2` is already in the tree (the core inflates with it), so a bundle is deflated and a
//! third-party archive is readable, with no new dependency.
//!
//! Deliberately small: no encryption, no ZIP64, no directories — a bundle of sound banks is a flat
//! set of files, and a file that needs more than this is one this reader refuses by name rather
//! than half-reading.

use std::fs;
use std::io::{Read, Write};
use std::path::Path;

use flate2::write::DeflateEncoder;
use flate2::Compression;

/// One entry to write: the name inside the archive and the file it comes from.
pub struct Entry {
    pub name: String,
    pub source: std::path::PathBuf,
}

/// One entry read back: the name inside the archive and its bytes.
pub struct Unpacked {
    pub name: String,
    pub data: Vec<u8>,
}

fn crc32(data: &[u8]) -> u32 {
    let mut crc = flate2::Crc::new();
    crc.update(data);
    crc.sum()
}

/// Write `entries` into `target` as a deflated ZIP. Returns the number of names written.
pub fn write(target: &Path, entries: &[Entry]) -> Result<usize, String> {
    let mut out = Vec::new();
    let mut directory = Vec::new();
    let mut written = 0usize;

    for entry in entries {
        let data = fs::read(&entry.source)
            .map_err(|error| format!("{}: {error}", entry.source.display()))?;
        let crc = crc32(&data);
        let mut encoder = DeflateEncoder::new(Vec::new(), Compression::default());
        encoder
            .write_all(&data)
            .map_err(|error| format!("{}: {error}", entry.name))?;
        let packed = encoder
            .finish()
            .map_err(|error| format!("{}: {error}", entry.name))?;
        let offset = out.len() as u32;
        let name = entry.name.as_bytes();

        out.extend_from_slice(&0x0403_4b50u32.to_le_bytes()); // local header
        out.extend_from_slice(&20u16.to_le_bytes()); // version needed
        out.extend_from_slice(&0x0800u16.to_le_bytes()); // UTF-8 names
        out.extend_from_slice(&8u16.to_le_bytes()); // deflate
        out.extend_from_slice(&0u16.to_le_bytes()); // time
        out.extend_from_slice(&0u16.to_le_bytes()); // date
        out.extend_from_slice(&crc.to_le_bytes());
        out.extend_from_slice(&(packed.len() as u32).to_le_bytes());
        out.extend_from_slice(&(data.len() as u32).to_le_bytes());
        out.extend_from_slice(&(name.len() as u16).to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes()); // extra length
        out.extend_from_slice(name);
        out.extend_from_slice(&packed);

        directory.extend_from_slice(&0x0201_4b50u32.to_le_bytes()); // central header
        directory.extend_from_slice(&20u16.to_le_bytes()); // version made by
        directory.extend_from_slice(&20u16.to_le_bytes()); // version needed
        directory.extend_from_slice(&0x0800u16.to_le_bytes()); // UTF-8 names
        directory.extend_from_slice(&8u16.to_le_bytes());
        directory.extend_from_slice(&0u16.to_le_bytes());
        directory.extend_from_slice(&0u16.to_le_bytes());
        directory.extend_from_slice(&crc.to_le_bytes());
        directory.extend_from_slice(&(packed.len() as u32).to_le_bytes());
        directory.extend_from_slice(&(data.len() as u32).to_le_bytes());
        directory.extend_from_slice(&(name.len() as u16).to_le_bytes());
        directory.extend_from_slice(&0u16.to_le_bytes()); // extra
        directory.extend_from_slice(&0u16.to_le_bytes()); // comment
        directory.extend_from_slice(&0u16.to_le_bytes()); // disk
        directory.extend_from_slice(&0u16.to_le_bytes()); // internal attributes
        directory.extend_from_slice(&0u32.to_le_bytes()); // external attributes
        directory.extend_from_slice(&offset.to_le_bytes());
        directory.extend_from_slice(name);
        written += 1;
    }

    let directory_at = out.len() as u32;
    out.extend_from_slice(&directory);
    out.extend_from_slice(&0x0605_4b50u32.to_le_bytes()); // end of central directory
    out.extend_from_slice(&0u16.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out.extend_from_slice(&(written as u16).to_le_bytes());
    out.extend_from_slice(&(written as u16).to_le_bytes());
    out.extend_from_slice(&(directory.len() as u32).to_le_bytes());
    out.extend_from_slice(&directory_at.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());

    fs::write(target, &out).map_err(|error| format!("{}: {error}", target.display()))?;
    Ok(written)
}

const MAX_ENTRIES: usize = 256;
const MAX_FILE: u64 = 128 * 1024 * 1024;
const MAX_TOTAL: u64 = 256 * 1024 * 1024;

fn safe_name(name: &str) -> bool {
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.ends_with(['.', ' '])
        || name
            .chars()
            .any(|c| c.is_control() || "<>:\"/\\|?*".contains(c))
    {
        return false;
    }
    let stem = name.split('.').next().unwrap_or("").to_ascii_uppercase();
    ![
        "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8",
        "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9",
    ]
    .contains(&stem.as_str())
}

/// Read a bounded flat bundle using the ZIP library's validated decoder and CRC checks.
pub fn read(archive: &Path) -> Result<Vec<Unpacked>, String> {
    let file = fs::File::open(archive).map_err(|e| e.to_string())?;
    if file.metadata().map_err(|e| e.to_string())?.len() > MAX_TOTAL {
        return Err("archive is too large".into());
    }
    let mut zip = ::zip::ZipArchive::new(file).map_err(|e| e.to_string())?;
    if zip.len() > MAX_ENTRIES {
        return Err("too many bundle entries".into());
    }
    let mut names = std::collections::HashSet::new();
    let mut total = 0u64;
    let mut entries = Vec::new();
    for i in 0..zip.len() {
        let file = zip.by_index(i).map_err(|e| e.to_string())?;
        let name = file.name().map_err(|e| e.to_string())?.into_owned();
        let kind = file.unix_mode().unwrap_or(0) & 0o170000;
        if !safe_name(&name) || file.is_dir() || (kind != 0 && kind != 0o100000) {
            return Err(format!("{name}: only plain file names are allowed"));
        }
        if !names.insert(name.to_uppercase()) {
            return Err(format!("{name}: duplicate file name"));
        }
        if file.size() > MAX_FILE {
            return Err(format!("{name}: file exceeds 128 MiB"));
        }
        total = total
            .checked_add(file.size())
            .ok_or("bundle size overflow")?;
        if total > MAX_TOTAL {
            return Err("bundle exceeds 256 MiB".into());
        }
        let expected = file.size();
        let mut data = Vec::new();
        file.take(MAX_FILE + 1)
            .read_to_end(&mut data)
            .map_err(|e| format!("{name}: {e}"))?;
        if data.len() as u64 != expected {
            return Err(format!("{name}: invalid decoded size"));
        }
        entries.push(Unpacked { name, data });
    }
    Ok(entries)
}

struct Staging {
    path: std::path::PathBuf,
    keep: bool,
}
impl Staging {
    fn new(root: &Path) -> Result<Self, String> {
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|e| e.to_string())?
            .as_nanos();
        let path = root.join(format!(".quoin-import-{}-{stamp}", std::process::id()));
        fs::create_dir(&path).map_err(|e| e.to_string())?;
        Ok(Self { path, keep: false })
    }
}
impl Drop for Staging {
    fn drop(&mut self) {
        if !self.keep {
            #[cfg(windows)]
            if let Ok(entries) = fs::read_dir(&self.path) {
                for entry in entries.flatten() {
                    if let Ok(meta) = fs::symlink_metadata(entry.path()) {
                        if meta.is_file() && !meta.file_type().is_symlink() && meta.permissions().readonly() {
                            let mut permissions = meta.permissions();
                            permissions.set_readonly(false);
                            let _ = fs::set_permissions(entry.path(), permissions);
                        }
                    }
                }
            }
            let _ = fs::remove_dir_all(&self.path);
        }
    }
}

/// Validate and stage every file before replacement, rolling back a failed commit.
pub fn extract_flat(archive: &Path, destination: &Path) -> Result<usize, String> {
    let entries = read(archive)?;
    fs::create_dir_all(destination).map_err(|e| e.to_string())?;
    if fs::symlink_metadata(destination)
        .map_err(|e| e.to_string())?
        .file_type()
        .is_symlink()
    {
        return Err("bundle destination cannot be a link".into());
    }
    let root = fs::canonicalize(destination).map_err(|e| e.to_string())?;
    let mut stage = Staging::new(&root)?;
    let mut existed = Vec::new();
    for (i, entry) in entries.iter().enumerate() {
        let target = root.join(&entry.name);
        let present = match fs::symlink_metadata(&target) {
            Ok(meta) if meta.file_type().is_symlink() || !meta.is_file() => {
                return Err(format!("{}: target is not a regular file", entry.name))
            }
            Ok(_) => true,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => false,
            Err(e) => return Err(e.to_string()),
        };
        fs::write(stage.path.join(format!("new-{i}")), &entry.data).map_err(|e| e.to_string())?;
        if present {
            fs::copy(&target, stage.path.join(format!("old-{i}"))).map_err(|e| e.to_string())?;
        }
        existed.push(present);
    }
    for (i, entry) in entries.iter().enumerate() {
        if let Err(error) = fs::rename(stage.path.join(format!("new-{i}")), root.join(&entry.name))
        {
            for j in (0..i).rev() {
                let target = root.join(&entries[j].name);
                let restored = if existed[j] {
                    fs::rename(stage.path.join(format!("old-{j}")), &target)
                } else {
                    fs::remove_file(&target)
                };
                if restored.is_err() {
                    stage.keep = true;
                }
            }
            return Err(if stage.keep {
                format!(
                    "commit failed: {error}; recovery files retained in {}",
                    stage.path.display()
                )
            } else {
                format!("commit failed; previous files restored: {error}")
            });
        }
    }
    Ok(entries.len())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture(names: &[&str]) -> (Staging, std::path::PathBuf) {
        let root = Staging::new(&std::env::temp_dir()).unwrap();
        let source = root.path.join("input");
        fs::write(&source, b"test payload").unwrap();
        let archive = root.path.join("bundle.zip");
        write(
            &archive,
            &names
                .iter()
                .map(|n| Entry {
                    name: n.to_string(),
                    source: source.clone(),
                })
                .collect::<Vec<_>>(),
        )
        .unwrap();
        (root, archive)
    }
    #[test]
    fn rejects_windows_and_posix_paths_before_writing() {
        for name in [
            "../outside.bbf",
            "C:/outside.bbf",
            "C:outside.bbf",
            "/outside.bbf",
            "\\\\server\\font",
            "dir/font.bbf",
            "a:stream",
            "NUL.bbf",
            "a.",
        ] {
            let (root, archive) = fixture(&["safe.bbf", name]);
            let target = root.path.join("out");
            assert!(extract_flat(&archive, &target).is_err(), "{name}");
            assert!(!target.join("safe.bbf").exists());
        }
    }
    #[test]
    fn rejects_case_collisions() {
        let (_root, archive) = fixture(&["Font.bbf", "font.bbf"]);
        assert!(read(&archive).is_err());
        let (_root, archive) = fixture(&["Σ.bbf", "ς.bbf"]);
        assert!(read(&archive).is_err());
    }
    #[test]
    fn replaces_existing_and_preserves_unrelated_files() {
        let (root, archive) = fixture(&["font.bbf", "bank.sf2"]);
        let out = root.path.join("out");
        fs::create_dir(&out).unwrap();
        fs::write(out.join("font.bbf"), b"old").unwrap();
        fs::write(out.join("other"), b"keep").unwrap();
        assert_eq!(extract_flat(&archive, &out).unwrap(), 2);
        assert_eq!(fs::read(out.join("font.bbf")).unwrap(), b"test payload");
        assert_eq!(fs::read(out.join("other")).unwrap(), b"keep");
        assert_eq!(fs::read_dir(out).unwrap().count(), 3);
    }
    #[test]
    fn rejects_existing_directory_without_partial_import() {
        let (root, archive) = fixture(&["safe.bbf", "occupied.bbf"]);
        let out = root.path.join("out");
        fs::create_dir_all(out.join("occupied.bbf")).unwrap();
        assert!(extract_flat(&archive, &out).is_err());
        assert!(!out.join("safe.bbf").exists());
    }
    #[test]
    fn rejects_crc_damage() {
        let (root, _) = fixture(&[]);
        let archive = root.path.join("bad.zip");
        let mut zip = ::zip::ZipWriter::new(fs::File::create(&archive).unwrap());
        zip.start_file(
            "font.bbf",
            ::zip::write::SimpleFileOptions::default()
                .compression_method(::zip::CompressionMethod::Stored),
        )
        .unwrap();
        zip.write_all(b"unique crc payload").unwrap();
        zip.finish().unwrap();
        let mut bytes = fs::read(&archive).unwrap();
        let at = bytes
            .windows(18)
            .position(|w| w == b"unique crc payload")
            .unwrap();
        bytes[at] ^= 1;
        fs::write(&archive, bytes).unwrap();
        assert!(read(&archive).is_err());
    }
    #[test]
    fn rejects_excess_entries() {
        let names: Vec<_> = (0..257).map(|i| format!("f{i}.bbf")).collect();
        let refs: Vec<_> = names.iter().map(String::as_str).collect();
        let (_root, archive) = fixture(&refs);
        assert!(read(&archive).is_err());
    }

    #[test]
    fn rejects_declared_expansion_before_allocating() {
        let (_root, archive) = fixture(&["font.bbf"]);
        let mut bytes = fs::read(&archive).unwrap();
        let at = bytes.windows(4).position(|w| w == 0x02014b50u32.to_le_bytes()).unwrap();
        let size = (MAX_FILE as u32 + 1).to_le_bytes();
        bytes[at + 24..at + 28].copy_from_slice(&size);
        bytes[22..26].copy_from_slice(&size);
        fs::write(&archive, bytes).unwrap();
        assert!(read(&archive).err().unwrap().contains("128 MiB"));
    }

    #[test]
    fn rejects_archive_symlinks() {
        let (_root, archive) = fixture(&["font.bbf"]);
        let mut bytes = fs::read(&archive).unwrap();
        let at = bytes.windows(4).position(|w| w == 0x02014b50u32.to_le_bytes()).unwrap();
        bytes[at + 5] = 3;
        bytes[at + 38..at + 42].copy_from_slice(&(0o120777u32 << 16).to_le_bytes());
        fs::write(&archive, bytes).unwrap();
        assert!(read(&archive).is_err());
    }

    #[cfg(windows)]
    #[test]
    fn failed_commit_restores_previous_files_and_cleans_staging() {
        let (root, archive) = fixture(&["first.bbf", "locked.bbf"]);
        let out = root.path.join("out");
        fs::create_dir(&out).unwrap();
        fs::write(out.join("first.bbf"), b"old first").unwrap();
        let locked = out.join("locked.bbf");
        fs::write(&locked, b"old locked").unwrap();
        let mut permissions = fs::metadata(&locked).unwrap().permissions();
        permissions.set_readonly(true);
        fs::set_permissions(&locked, permissions).unwrap();
        let result = extract_flat(&archive, &out);
        let first = fs::read(out.join("first.bbf")).unwrap();
        let second = fs::read(&locked).unwrap();
        let mut permissions = fs::metadata(&locked).unwrap().permissions();
        permissions.set_readonly(false);
        fs::set_permissions(&locked, permissions).unwrap();
        assert!(result.is_err());
        assert_eq!(first, b"old first");
        assert_eq!(second, b"old locked");
        assert_eq!(fs::read_dir(out).unwrap().count(), 2);
    }
}
