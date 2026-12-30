use serde_json::{json, Value};
use std::{
    fs,
    path::{Path, PathBuf},
};
pub fn load(path: &Path) -> Value {
    fs::read(path)
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .filter(Value::is_object)
        .unwrap_or_else(|| json!({}))
}
pub fn save(path: &Path, value: &Value) -> Result<(), String> {
    let temp = path.with_extension("new");
    fs::write(&temp, value.to_string()).map_err(|e| e.to_string())?;
    fs::rename(temp, path).map_err(|e| e.to_string())
}
fn bundle_dir(root:&Path,module:&Path)->Option<PathBuf>{
    let module=fs::canonicalize(module).ok()?;
    let relative=module.strip_prefix(root).ok()?;
    let first=relative.components().next()?;
    if !matches!(first,std::path::Component::Normal(_)){return None;}
    let folder=root.join(first.as_os_str());
    folder.is_dir().then_some(folder)
}
pub fn trash(
    root: &Path,
    paths: &[PathBuf],
    entries: &[quoin::library::Entry],
) -> Result<String, String> {
    let home = root.parent().ok_or("Invalid library")?;
    let bin = home.join("trash");
    fs::create_dir_all(&bin).map_err(|e| e.to_string())?;
    let manifest = bin.join("latest.json");
    if manifest.exists() {
        return Err("请先撤销上次移除，或清空回收区".into());
    }
    let canonical = fs::canonicalize(root.join("mod")).map_err(|e| e.to_string())?;
    let mut moved = Vec::<Value>::new();
    let mut folders = std::collections::BTreeSet::new();
    for path in paths {
        if !entries.iter().any(|e| e.mod_path == *path) {
            continue;
        }
        let Some(dir)=bundle_dir(&canonical,path) else {continue};
        if entries.iter().any(|e|bundle_dir(&canonical,&e.mod_path).as_ref()==Some(&dir)&&!paths.contains(&e.mod_path)){continue;}
        if !folders.insert(dir.clone()) {
            continue;
        }
        let name = dir.file_name().ok_or("Invalid module")?;
        let destination = bin.join(name);
        if destination.exists() {
            return Err("回收区存在同名目录".into());
        }
        let mif = root
            .join("mif")
            .join(format!("{}.mif", name.to_string_lossy()));
        let saved_mif = bin.join(format!("{}.mif", name.to_string_lossy()));
        if saved_mif.exists() {
            return Err("回收区存在同名清单".into());
        }
        fs::rename(&dir, &destination).map_err(|e| e.to_string())?;
        if mif.is_file() {
            if let Err(e) = fs::rename(&mif, &saved_mif) {
                let _ = fs::rename(&destination, &dir);
                return Err(e.to_string());
            }
        }
        moved.push(json!({"name":name.to_string_lossy(),"mif":saved_mif.exists()}));
        if let Err(e) = save(&manifest, &json!(moved)) {
            let _ = fs::rename(&destination, &dir);
            if saved_mif.exists() {
                let _ = fs::rename(&saved_mif, &mif);
            }
            return Err(e);
        }
    }
    if moved.is_empty(){return Err("没有可移除目录；共享目录中的应用需一并选择".into());}
    Ok(format!("已将 {} 个应用目录移入回收区", moved.len()))
}
pub fn undo(root: &Path) -> Result<String, String> {
    let bin = root.parent().ok_or("Invalid library")?.join("trash");
    let manifest = bin.join("latest.json");
    let data: Vec<Value> = fs::read(&manifest)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .ok_or("没有可撤销的移除")?;
    for v in &data {
        let name = v["name"].as_str().ok_or("Invalid recovery record")?;
        if !valid(name) {
            return Err("Invalid recovery path".into());
        }
        if root.join("mod").join(name).exists()
            || (v["mif"] == true && root.join("mif").join(format!("{name}.mif")).exists())
        {
            return Err("存在同名应用，无法覆盖恢复".into());
        }
    }
    let mut remaining = data.clone();
    for v in data {
        let name = v["name"].as_str().unwrap();
        let source = bin.join(name);
        let target = root.join("mod").join(name);
        fs::rename(&source, &target).map_err(|e| e.to_string())?;
        if v["mif"] == true {
            if let Err(e) = fs::rename(
                bin.join(format!("{name}.mif")),
                root.join("mif").join(format!("{name}.mif")),
            ) {
                let _ = fs::rename(target, source);
                return Err(e.to_string());
            }
        }
        remaining.remove(0);
        save(&manifest, &json!(remaining))?;
    }
    fs::remove_file(manifest).map_err(|e| e.to_string())?;
    Ok("已撤销移除，游戏与存档已恢复".into())
}
fn valid(name: &str) -> bool {
    !name.is_empty() && !name.contains(['/', '\\', ':']) && name != "." && name != ".."
}
pub fn empty(root: &Path) -> Result<String, String> {
    let bin = root.parent().ok_or("Invalid library")?.join("trash");
    if bin.is_symlink() {
        return Err("Invalid trash directory".into());
    }
    if bin.exists() {
        fs::remove_dir_all(bin).map_err(|e| e.to_string())?;
    }
    Ok("回收区已清空".into())
}
