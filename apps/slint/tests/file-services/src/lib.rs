// The production file-service modules only need Entry.mod_path; no emulator or UI is run.
extern crate self as quoin;
extern crate self as tempfile;
pub mod library {pub struct Entry {pub mod_path:std::path::PathBuf}}
pub struct TempDir(std::path::PathBuf);
impl TempDir {pub fn path(&self)->&std::path::Path{&self.0}}
impl Drop for TempDir{fn drop(&mut self){let _=std::fs::remove_dir_all(&self.0);}}
pub fn tempdir()->std::io::Result<TempDir>{static ID:std::sync::atomic::AtomicU64=std::sync::atomic::AtomicU64::new(0);let p=std::env::temp_dir().join(format!("quoin-file-service-{}-{}-{}",std::process::id(),std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos(),ID.fetch_add(1,std::sync::atomic::Ordering::Relaxed)));std::fs::create_dir(&p)?;Ok(TempDir(p))}
#[path="../../../../qt/bridge/src/game_import.rs"]mod game_import;
#[path="../../../src/library_backup.rs"]mod backup;
#[path="../../../src/library_state.rs"]mod state;
#[cfg(test)]mod tests{
use super::*;use std::{fs,path::{Path,PathBuf}};
fn package(home:&Path,id:&str)->(PathBuf,library::Entry){let root=home.join("games");let module=root.join("mod").join(id).join("main.mod");fs::create_dir_all(module.parent().unwrap()).unwrap();fs::create_dir_all(root.join("mif")).unwrap();fs::write(&module,b"module").unwrap();fs::write(module.parent().unwrap().join("save.dat"),b"progress").unwrap();fs::write(root.join("mif").join(format!("{id}.mif")),b"manifest").unwrap();(root,library::Entry{mod_path:module})}
#[test]fn dotted_ids_survive_trash_undo(){let h=tempdir().unwrap();let(root,e)=package(h.path(),"game.version.1");state::trash(&root,&[e.mod_path.clone()],&[library::Entry{mod_path:e.mod_path.clone()}]).unwrap();assert!(!e.mod_path.exists());assert!(!root.join("mif/game.version.1.mif").exists());state::undo(&root).unwrap();assert_eq!(fs::read(e.mod_path.parent().unwrap().join("save.dat")).unwrap(),b"progress");assert!(root.join("mif/game.version.1.mif").exists());}
#[test]fn unselected_sibling_module_is_preserved(){let h=tempdir().unwrap();let(root,e)=package(h.path(),"multi");let sibling=e.mod_path.parent().unwrap().join("other.mod");fs::write(&sibling,b"other").unwrap();assert!(state::trash(&root,&[e.mod_path.clone()],&[library::Entry{mod_path:e.mod_path.clone()},library::Entry{mod_path:sibling.clone()}]).is_err());assert!(e.mod_path.exists()&&sibling.exists());}
#[test]fn recovery_refuses_to_overwrite_newer_import(){let h=tempdir().unwrap();let(root,e)=package(h.path(),"game");state::trash(&root,&[e.mod_path.clone()],&[library::Entry{mod_path:e.mod_path.clone()}]).unwrap();fs::create_dir_all(e.mod_path.parent().unwrap()).unwrap();fs::write(&e.mod_path,b"new module").unwrap();assert!(state::undo(&root).is_err());assert_eq!(fs::read(&e.mod_path).unwrap(),b"new module");assert!(h.path().join("trash/game/save.dat").exists());}
#[test]fn scoped_export_contains_only_selected_resources_and_saves(){let h=tempdir().unwrap();let(root,e)=package(h.path(),"one");package(h.path(),"two");let out=h.path().join("selected.zip");backup::export_selected(&root,&out,&[e.mod_path]).unwrap();let mut z=zip::ZipArchive::new(fs::File::open(out).unwrap()).unwrap();assert!(z.by_name("mod/one/save.dat").is_ok());assert!(z.by_name("mif/one.mif").is_ok());assert!(z.by_name("mod/two/main.mod").is_err());}
#[test]fn clearing_trash_does_not_touch_library(){let h=tempdir().unwrap();let(root,e)=package(h.path(),"one");let(_,other)=package(h.path(),"two");state::trash(&root,&[e.mod_path.clone()],&[library::Entry{mod_path:e.mod_path.clone()},library::Entry{mod_path:other.mod_path.clone()}]).unwrap();state::empty(&root).unwrap();assert!(other.mod_path.exists());assert!(state::undo(&root).is_err());}
}


#[cfg(test)]mod nested_tests {
use super::*;
#[test]fn nested_bundle_export_and_undo_preserve_resources(){
let h=tempdir().unwrap();let root=h.path().join("games");let module=root.join("mod/bundle/sub/game.mod");std::fs::create_dir_all(module.parent().unwrap()).unwrap();std::fs::create_dir_all(root.join("mif")).unwrap();std::fs::write(&module,b"module").unwrap();std::fs::write(root.join("mod/bundle/data.bin"),b"resource").unwrap();std::fs::write(root.join("mif/bundle.mif"),b"mif").unwrap();
let out=h.path().join("export.zip");backup::export_selected(&root,&out,&[module.clone()]).unwrap();let mut z=zip::ZipArchive::new(std::fs::File::open(out).unwrap()).unwrap();assert!(z.by_name("mod/bundle/data.bin").is_ok());
state::trash(&root,&[module.clone()],&[library::Entry{mod_path:module.clone()}]).unwrap();assert!(!module.exists());state::undo(&root).unwrap();assert!(module.exists()&&root.join("mod/bundle/data.bin").exists());
}
#[test]fn nested_unselected_sibling_blocks_whole_bundle_removal(){let h=tempdir().unwrap();let root=h.path().join("games");let a=root.join("mod/bundle/a/one.mod");let b=root.join("mod/bundle/b/two.mod");for p in [&a,&b]{std::fs::create_dir_all(p.parent().unwrap()).unwrap();std::fs::write(p,b"module").unwrap();}assert!(state::trash(&root,&[a.clone()],&[library::Entry{mod_path:a.clone()},library::Entry{mod_path:b.clone()}]).is_err());assert!(a.exists()&&b.exists());}
}
