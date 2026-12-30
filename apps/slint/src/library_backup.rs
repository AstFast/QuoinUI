use std::{
    fs,
    io::{Read, Write},
    path::{Component, Path},
};
const MAX: u64 = 480 * 1024 * 1024;
const COUNT: usize = 20000;
fn error(e: impl std::fmt::Display) -> String {
    e.to_string()
}
fn safe(name: &str) -> Result<std::path::PathBuf, String> {
    if name.contains(['\\', ':']) || name.starts_with('/') {
        return Err("Unsafe backup path".into());
    }
    let path = Path::new(name);
    if name.is_empty()
        || !path.components().all(|p| matches!(p, Component::Normal(_)))
        || name
            .split('/')
            .any(|p| p.is_empty() || p.ends_with(['.', ' ']) || p.chars().any(char::is_control))
    {
        return Err("Unsafe backup path".into());
    }
    Ok(path.to_owned())
}
pub fn export(root: &Path, target: &Path) -> Result<(), String> {
    export_filtered(root, target, None)
}
pub fn export_selected(
    root: &Path,
    target: &Path,
    modules: &[std::path::PathBuf],
) -> Result<(), String> {
    let mod_root = fs::canonicalize(root.join("mod")).map_err(error)?;
    let names: std::collections::HashSet<String> = modules
        .iter()
        .filter_map(|p|fs::canonicalize(p).ok())
        .filter_map(|p|p.strip_prefix(&mod_root).ok().and_then(|r|r.components().next()).and_then(|c|match c {Component::Normal(id)=>Some(id.to_string_lossy().into_owned()),_=>None}))
        .collect();
    if names.is_empty() {
        return Err("No exportable applications".into());
    }
    export_filtered(root, target, Some(&names))
}
fn export_filtered(
    root: &Path,
    target: &Path,
    selected: Option<&std::collections::HashSet<String>>,
) -> Result<(), String> {
    let pending = target.with_extension("pending");
    let result = (|| {
        let mut zip = zip::ZipWriter::new(fs::File::create(&pending).map_err(error)?);
        let mut todo = vec![root.to_owned()];
        let mut count = 0;
        let mut total = 0;
        while let Some(dir) = todo.pop() {
            for entry in fs::read_dir(dir).map_err(error)? {
                let entry = entry.map_err(error)?;
                let kind = entry.file_type().map_err(error)?;
                if let Some(names) = selected {
                    let path = entry.path();
                    let relative = path
                        .strip_prefix(root)
                        .map_err(error)?
                        .to_string_lossy()
                        .replace('\\', "/");
                    let parts: Vec<_> = relative.split('/').collect();
                    let keep = match parts.as_slice() {
                        ["mod"] | ["mif"] => true,
                        ["mod", id, ..] => names.contains(*id),
                        ["mif", file] => file
                            .strip_suffix(".mif")
                            .is_some_and(|id| names.contains(id)),
                        _ => false,
                    };
                    if !keep {
                        continue;
                    }
                }
                if kind.is_symlink() {
                    return Err("Linked files cannot be backed up".into());
                }
                if kind.is_dir() {
                    count += 1;
                    if count > COUNT {
                        return Err("Backup exceeds limits".into());
                    }
                    let path = entry.path();
                    let name = path
                        .strip_prefix(root)
                        .map_err(error)?
                        .to_string_lossy()
                        .replace('\\', "/");
                    safe(&name)?;
                    zip.add_directory(format!("{name}/"), zip::write::SimpleFileOptions::default())
                        .map_err(error)?;
                    todo.push(path);
                    continue;
                }
                if !kind.is_file() {
                    return Err("Special file cannot be backed up".into());
                }
                count += 1;
                let size = entry.metadata().map_err(error)?.len();
                total += size;
                if count > COUNT || total > MAX {
                    return Err("Backup exceeds limits".into());
                }
                let path = entry.path();
                let name = path
                    .strip_prefix(root)
                    .map_err(error)?
                    .to_string_lossy()
                    .replace('\\', "/");
                safe(&name)?;
                zip.start_file(
                    name,
                    zip::write::SimpleFileOptions::default()
                        .compression_method(zip::CompressionMethod::Deflated),
                )
                .map_err(error)?;
                let mut source = fs::File::open(path).map_err(error)?.take(size + 1);
                let copied = std::io::copy(&mut source, &mut zip).map_err(error)?;
                if copied != size {
                    return Err("Library changed during backup".into());
                }
            }
        }
        zip.finish().map_err(error)?.sync_all().map_err(error)?;
        if target.exists() {
            fs::remove_file(target).map_err(error)?;
        }
        fs::rename(&pending, target).map_err(error)
    })();
    if result.is_err() {
        let _ = fs::remove_file(pending);
    }
    result
}
pub fn restore(root: &Path, source: &Path) -> Result<(), String> {
    let stage = root.with_extension("restore-stage");
    let previous = root.with_extension("before-restore");
    // Never delete an earlier recovery directory automatically.
    if stage.exists() || previous.exists() {
        return Err("An earlier recovery directory needs attention".into());
    }
    fs::create_dir(&stage).map_err(error)?;
    let result = (|| {
        let mut zip =
            zip::ZipArchive::new(fs::File::open(source).map_err(error)?).map_err(error)?;
        if zip.len() > COUNT {
            return Err("Too many backup entries".into());
        }
        let mut total = 0u64;
        let mut seen = std::collections::HashSet::new();
        for i in 0..zip.len() {
            let mut entry = zip.by_index(i).map_err(error)?;
            let name = entry
                .name()
                .map_err(error)?
                .trim_end_matches('/')
                .to_owned();
            let relative = safe(&name)?;
            if !seen.insert(name.to_lowercase())
                || entry.unix_mode().is_some_and(|m| m & 0o170000 == 0o120000)
            {
                return Err("Duplicate or linked backup entry".into());
            }
            let target = stage.join(relative);
            if entry.is_dir() {
                fs::create_dir_all(target).map_err(error)?;
                continue;
            }
            if entry.size() > MAX - total {
                return Err("Backup exceeds limits".into());
            }
            fs::create_dir_all(target.parent().ok_or("Missing parent")?).map_err(error)?;
            let mut file = fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(target)
                .map_err(error)?;
            let copied =
                std::io::copy(&mut (&mut entry).take(MAX - total + 1), &mut file).map_err(error)?;
            total += copied;
            if total > MAX {
                return Err("Backup exceeds limits".into());
            }
            file.flush().map_err(error)?;
            file.sync_all().map_err(error)?;
        }
        if !stage.join("mod").is_dir() || !stage.join("mif").is_dir() {
            return Err("Not a Quoin filesystem backup".into());
        }
        fs::rename(root, &previous).map_err(error)?;
        if let Err(e) = fs::rename(&stage, root) {
            let _ = fs::rename(&previous, root);
            return Err(error(e));
        }
        // Keep the previous library as a recovery copy. A later restore requires explicit cleanup.
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(stage);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    fn library(parent: &Path) -> std::path::PathBuf {
        let root = parent.join("games");
        fs::create_dir_all(root.join("mod/test")).unwrap();
        fs::create_dir_all(root.join("mif")).unwrap();
        fs::write(root.join("mod/test/progress.dat"), b"real saved progress").unwrap();
        fs::write(root.join("mif/test.mif"), b"manifest").unwrap();
        root
    }
    fn archive(path: &Path, names: &[&str]) {
        let mut zip = zip::ZipWriter::new(fs::File::create(path).unwrap());
        for name in names {
            zip.start_file(*name, zip::write::SimpleFileOptions::default())
                .unwrap();
            zip.write_all(b"payload").unwrap();
        }
        zip.finish().unwrap();
    }
    #[test]
    fn backup_restores_resources_and_saves_and_retains_previous_library() {
        let home = tempfile::tempdir().unwrap();
        let root = library(home.path());
        let backup = home.path().join("backup.zip");
        export(&root, &backup).unwrap();
        fs::write(root.join("mod/test/progress.dat"), b"newer progress").unwrap();
        restore(&root, &backup).unwrap();
        assert_eq!(
            fs::read(root.join("mod/test/progress.dat")).unwrap(),
            b"real saved progress"
        );
        assert_eq!(
            fs::read(
                root.with_extension("before-restore")
                    .join("mod/test/progress.dat")
            )
            .unwrap(),
            b"newer progress"
        );
        assert!(restore(&root, &backup).is_err());
    }
    #[test]
    fn traversal_and_duplicates_leave_original_untouched() {
        for names in [
            vec!["../escape"],
            vec!["mod/Test", "mod/test"],
            vec!["C:/escape"],
            vec!["/escape"],
        ] {
            let home = tempfile::tempdir().unwrap();
            let root = library(home.path());
            let backup = home.path().join("bad.zip");
            archive(&backup, &names);
            assert!(restore(&root, &backup).is_err());
            assert_eq!(
                fs::read(root.join("mod/test/progress.dat")).unwrap(),
                b"real saved progress"
            );
            assert!(!root.with_extension("restore-stage").exists());
            assert!(!root.with_extension("before-restore").exists());
        }
    }
    #[test]
    fn unrelated_zip_is_not_a_library_backup() {
        let home = tempfile::tempdir().unwrap();
        let root = library(home.path());
        let backup = home.path().join("bad.zip");
        archive(&backup, &["readme.txt"]);
        assert!(restore(&root, &backup).is_err());
        assert!(root.join("mod/test/progress.dat").is_file());
    }
}
