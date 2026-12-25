//! Game import preserves explicit package boundaries and the handset filesystem layout.
use std::{collections::{BTreeMap, HashSet}, fs, io::{Read, Write}, path::Path};
use serde_json::{json, Value};
const MAX: u64 = 512 * 1024 * 1024;
const COUNT: usize = 20000;
type Files = BTreeMap<String, Vec<u8>>;

fn safe(name: &str) -> Result<String, String> {
    let name = name.replace('\\', "/");
    let name = name.strip_prefix("fs:/").map(|s| format!("fs/{s}")).unwrap_or(name);
    if name.starts_with('/') || name.split('/').any(|p| p.is_empty() || p == "." || p == ".." || p.ends_with(['.', ' ']) || p.chars().any(|c| c.is_control() || "<>:\"|?*".contains(c)) || {
        let stem = p.split('.').next().unwrap_or("").to_uppercase();
        ["CON","PRN","AUX","NUL"].contains(&stem.as_str()) || (stem.len()==4 && (stem.starts_with("COM") || stem.starts_with("LPT")) && stem.as_bytes()[3].is_ascii_digit())
    }) { return Err(format!("unsafe path: {name}")); }
    Ok(name)
}

fn collect(source: &Path, destination: &Path) -> Result<Files, String> {
    let mut files = Files::new(); let mut seen = HashSet::new(); let mut total = 0u64;
    let mut insert = |name: String, data: Vec<u8>| -> Result<(),String> {
        let name = safe(&name)?;
        total = total.checked_add(data.len() as u64).ok_or("size overflow")?;
        if files.len() >= COUNT || total > MAX || !seen.insert(name.to_uppercase()) { return Err("duplicate path or import limits exceeded".into()); }
        files.insert(name,data); Ok(())
    };
    if source.is_dir() {
        let root = fs::canonicalize(source).map_err(|e|e.to_string())?;
        if destination.starts_with(&root) { return Err("library cannot be inside the source folder".into()); }
        let mut todo = vec![root.clone()]; let mut entries = 0;
        while let Some(dir) = todo.pop() {
            for entry in fs::read_dir(dir).map_err(|e|e.to_string())? {
                let entry=entry.map_err(|e|e.to_string())?; let kind=entry.file_type().map_err(|e|e.to_string())?;
                if entry.path() == root.join(".quoin-game-import.lock") { continue; }
                entries+=1; if entries>COUNT { return Err("too many source entries".into()); }
                if kind.is_symlink() || (!kind.is_file() && !kind.is_dir()) { return Err("linked/special entries are not supported".into()); }
                if kind.is_dir() { todo.push(entry.path()); continue; }
                if entry.metadata().map_err(|e|e.to_string())?.len()>MAX { return Err("file exceeds import limit".into()); }
                insert(entry.path().strip_prefix(&root).unwrap().to_string_lossy().into_owned(), fs::read(entry.path()).map_err(|e|e.to_string())?)?;
            }
        }
    } else {
        if !source.extension().is_some_and(|x|x.eq_ignore_ascii_case("zip")) { return Err("select a ZIP or a complete game folder, not a module".into()); }
        let file=fs::File::open(source).map_err(|e|e.to_string())?;
        if file.metadata().map_err(|e|e.to_string())?.len()>MAX { return Err("ZIP exceeds import limit".into()); }
        let mut zip=::zip::ZipArchive::new(file).map_err(|e|e.to_string())?;
        if zip.len()>COUNT { return Err("too many archive entries".into()); }
        let mut declared=0u64;
        for i in 0..zip.len() {
            let entry=zip.by_index(i).map_err(|e|e.to_string())?;
            let name=entry.name().map_err(|e|e.to_string())?.into_owned();
            safe(name.trim_end_matches('/'))?;
            let kind=entry.unix_mode().unwrap_or(0)&0o170000;
            if kind!=0 && kind!=0o100000 && kind!=0o040000 { return Err("linked/special ZIP entry".into()); }
            if entry.is_dir() { continue; }
            declared=declared.checked_add(entry.size()).ok_or("ZIP size overflow")?;
            if declared>MAX { return Err("ZIP expansion exceeds import limit".into()); }
            let mut bytes=Vec::new(); entry.take(MAX+1).read_to_end(&mut bytes).map_err(|e|e.to_string())?;
            insert(name,bytes)?;
        }
    }
    if files.is_empty() { return Err("empty package".into()); }
    Ok(files)
}

fn module(name: &str) -> bool { let n=name.to_lowercase(); n.ends_with(".mod") || n.ends_with(".dll") }

fn plan(files: Files, fallback: &str) -> Result<BTreeMap<String,Files>,String> {
    let mut groups = BTreeMap::<String,Files>::new();
    // mod/<id> is authoritative; wrapper directories and fs/ are containers only.
    let roots: HashSet<String> = files.keys().filter_map(|name| {
        let parts:Vec<_>=name.split('/').collect();
        parts.iter().position(|p|p.eq_ignore_ascii_case("mod")).filter(|&i|parts.len()>i+2)
            .map(|i|parts[..i].join("/"))
    }).collect();
    if !roots.is_empty() {
        for (name,bytes) in files {
            let mut matched=false;
            for prefix in &roots {
                let rel=name.strip_prefix(&format!("{prefix}{}",if prefix.is_empty(){""}else{"/"}));
                let Some(rel)=rel else {continue}; let parts:Vec<_>=rel.split('/').collect();
                if rel == ".quoin-game-import.lock" { matched=true; break; }
                if parts.len()>2 && parts[0].eq_ignore_ascii_case("mod") {
                    let id=parts[1].to_string();
                    let target=format!("mod/{id}/{}",parts[2..].join("/"));
                    if groups.entry(id).or_default().insert(target,bytes.clone()).is_some() {return Err("package path collision".into());}
                    matched=true;break;
                }
                if parts.len()==2 && parts[0].eq_ignore_ascii_case("mif") && parts[1].to_lowercase().ends_with(".mif") {
                    let id=parts[1][..parts[1].len()-4].to_string();
                    if groups.entry(id.clone()).or_default().insert(format!("mif/{id}.mif"),bytes.clone()).is_some() {return Err("manifest collision".into());}
                    matched=true;break;
                }
            }
            if !matched { return Err(format!("unassigned resource outside mif/mod: {name}")); }
        }
    } else {
        // Explicit folders (or the sole wrapper directory in a ZIP) define a flat package.
        let mut files=files; let mut id=fallback.to_string();
        loop {
            let first=files.keys().next().unwrap().split('/').next().unwrap().to_string();
            if files.keys().all(|p|p.starts_with(&format!("{first}/"))) {
                files=files.into_iter().map(|(p,b)|(p[first.len()+1..].to_string(),b)).collect(); id=first;
            } else {break;}
        }
        safe(&id)?;
        if !files.keys().any(|p|module(p)) { return Err("no game module in selected package".into()); }
        let flat_mifs:Vec<_>=files.keys().filter(|p|!p.contains('/')&&p.to_lowercase().ends_with(".mif")).cloned().collect();
        if flat_mifs.len()>1 { return Err("multiple manifests: supply an explicit mif/mod layout".into()); }
        let mut output=Files::new();
        for (path,bytes) in files {
            // Keep loose manifests at their resource path as well as the app registration path.
            if flat_mifs.first()==Some(&path) { output.insert(format!("mif/{id}.mif"),bytes.clone()); }
            output.insert(format!("mod/{id}/{path}"),bytes);
        }
        groups.insert(id,output);
    }
    let mut names=HashSet::new();
    for (id,files) in &groups {
        if !names.insert(id.to_uppercase()) || !files.keys().any(|p|p.starts_with("mod/")&&module(p)) { return Err(format!("ambiguous or incomplete package: {id}")); }
    }
    Ok(groups)
}

fn commit(root: &Path, id: &str, files: &Files) -> Result<(),String> {
    for dir in [root.to_path_buf(),root.join("mod"),root.join("mif")] {
        if fs::symlink_metadata(&dir).is_ok_and(|m|m.file_type().is_symlink()) {return Err("linked destination directory".into());}
        fs::create_dir_all(&dir).map_err(|e|e.to_string())?;
    }
    let lock=root.join(".quoin-game-import.lock");
    if fs::symlink_metadata(&lock).is_ok_and(|m|m.file_type().is_symlink()) {return Err("linked import lock".into());}
    let lock_file=fs::OpenOptions::new().read(true).write(true).create(true).truncate(false).open(&lock).map_err(|e|format!("cannot reserve import: {e}"))?;
    lock_file.try_lock().map_err(|e|format!("another import is active: {e}"))?;
    let target=root.join("mod").join(id); let manifest=root.join("mif").join(format!("{id}.mif"));
    if fs::symlink_metadata(&target).is_ok() || fs::symlink_metadata(&manifest).is_ok() {return Err("already installed; existing files and saves were preserved".into());}
    let stage=root.join(format!(".quoin-game-{}-{}",std::process::id(),std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos()));
    fs::create_dir(&stage).map_err(|e|e.to_string())?;
    let result=(|| {
        for (path,bytes) in files {let dest=stage.join(path);fs::create_dir_all(dest.parent().unwrap()).map_err(|e|e.to_string())?;fs::write(dest,bytes).map_err(|e|e.to_string())?;}
        // Reserve the manifest without replacing another import's registration.
        let staged_mif=stage.join("mif").join(format!("{id}.mif"));
        let mut installed_manifest=false;
        if staged_mif.exists() {
            let mut out=fs::OpenOptions::new().write(true).create_new(true).open(&manifest).map_err(|e|e.to_string())?;
            if let Err(error)=fs::read(&staged_mif).and_then(|bytes|out.write_all(&bytes)).and_then(|_|out.sync_all()) {
                drop(out); let _=fs::remove_file(&manifest); return Err(error.to_string());
            }
            installed_manifest=true;
        }
        if let Err(error)=fs::rename(stage.join("mod").join(id),&target) {
            if installed_manifest {let _=fs::remove_file(&manifest);} return Err(error.to_string());
        }
        Ok(())
    })();
    let _=fs::remove_dir_all(&stage); result
}

pub fn import(source: &Path, root: &Path) -> Vec<Value> {
    let run=|| -> Result<Vec<Value>,String> {
        fs::create_dir_all(root).map_err(|e|e.to_string())?;
        let root=fs::canonicalize(root).map_err(|e|e.to_string())?;
        let fallback=(if source.is_dir(){source.file_name()}else{source.file_stem()}).and_then(|x|x.to_str()).ok_or("invalid package name")?;
        let groups=plan(collect(source,&root)?,fallback)?;
        Ok(groups.into_iter().map(|(id,files)|match commit(&root,&id,&files) {
            Ok(())=>json!({"path":format!("{} / {id}",source.display()),"installed":true,"files":files.len(),"skipped":0}),
            Err(error)=>json!({"path":format!("{} / {id}",source.display()),"installed":false,"error":error}),
        }).collect())
    };
    run().unwrap_or_else(|error|vec![json!({"path":source.display().to_string(),"installed":false,"error":error})])
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;
    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            let path=std::env::temp_dir().join(format!("quoin-fs-import-{}-{}",std::process::id(),std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos()));
            fs::create_dir(&path).unwrap(); Self(path)
        }
        fn zip(&self, name: &str, entries: &[(&str,&[u8])]) -> PathBuf {
            let path=self.0.join(name); let mut zip=::zip::ZipWriter::new(fs::File::create(&path).unwrap());
            for (name,data) in entries {zip.start_file(*name,::zip::write::SimpleFileOptions::default()).unwrap();zip.write_all(data).unwrap();}
            zip.finish().unwrap(); path
        }
    }
    impl Drop for Fixture { fn drop(&mut self) { assert!(self.0.starts_with(std::env::temp_dir()));let _=fs::remove_dir_all(&self.0); } }
    #[test] fn folder_and_zip_import_into_fs_root_without_overwriting_saves() {
        let fixture=Fixture::new(); let source=fixture.0.join("source/fs"); let root=fixture.0.join("target");
        fs::create_dir_all(source.join("mod/42/assets")).unwrap();fs::create_dir_all(source.join("mif")).unwrap();
        fs::write(source.join("mod/42/main.mod"),b"module").unwrap();
        fs::write(source.join("mod/42/assets/image.dat"),b"art").unwrap();
        fs::write(source.join("mif/42.mif"),b"manifest").unwrap();
        assert_eq!(import(&source,&root)[0]["installed"],true);
        assert_eq!(fs::read(root.join("mif/42.mif")).unwrap(),b"manifest");
        assert_eq!(fs::read(root.join("mod/42/assets/image.dat")).unwrap(),b"art");
        assert!(!root.join("fs").exists());
        fs::write(root.join("mod/42/save.dat"),b"progress").unwrap();
        let zip=fixture.zip("batch.zip",&[("wrapper/fs/mod/42/main.mod",b"replacement"),("wrapper/fs/mif/42.mif",b"bad"),("wrapper/fs/mod/84/other.dll",b"second"),("wrapper/fs/mif/84.mif",b"second manifest")]);
        let report=import(&zip,&root);
        assert_eq!(report[0]["installed"],false);assert_eq!(report[1]["installed"],true);
        assert_eq!(fs::read(root.join("mod/42/save.dat")).unwrap(),b"progress");
        assert_eq!(fs::read(root.join("mif/42.mif")).unwrap(),b"manifest");
        assert_eq!(fs::read(root.join("mod/84/other.dll")).unwrap(),b"second");
    }
    #[test] fn rejects_zip_traversal_and_ambiguous_manifest_without_partial_install() {
        let fixture=Fixture::new();let root=fixture.0.join("target");
        let zip=fixture.zip("bad.zip",&[("mod/42/main.mod",b"module"),("../escaped",b"bad")]);
        assert_eq!(import(&zip,&root)[0]["installed"],false); assert!(!root.join("mod/42").exists());
        let zip=fixture.zip("flat.zip",&[("game.mod",b"module"),("a.mif",b"a"),("b.mif",b"b")]);
        assert_eq!(import(&zip,&root)[0]["installed"],false); assert!(!root.join("mod/flat").exists());
    }
    #[test] fn explicit_layout_preserves_external_resources() {
        let files=Files::from([("wrap/fs/mod/42/bin/main.mod".into(),vec![1]),("wrap/fs/mod/42/art/a.dat".into(),vec![2]),("wrap/fs/mif/42.mif".into(),vec![3])]);
        let groups=plan(files,"ignored").unwrap();
        assert_eq!(groups["42"]["mod/42/art/a.dat"],vec![2]);
        assert_eq!(groups["42"]["mif/42.mif"],vec![3]);
    }
    #[test] fn rejects_unsafe_names_and_orphan_resources() {
        for name in ["../x","C:/x","a/../x","a/NUL.txt","a//b","/root"] {assert!(safe(name).is_err());}
        assert!(plan(Files::from([("mod/42/main.mod".into(),vec![]),("lost.dat".into(),vec![])]),"x").is_err());
    }
}
