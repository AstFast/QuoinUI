#[cfg(target_os="android")]mod pad_touch;
use slint::{ComponentHandle, Model, ModelRc, VecModel};
use std::{
    cell::RefCell,
    collections::BTreeSet,
    path::PathBuf,
    rc::Rc,
    sync::{
        atomic::{AtomicU32, Ordering},
        mpsc, Arc,
    },
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
slint::include_modules!();
#[rustfmt::skip]
#[path = "../../qt/bridge/src/game_import.rs"]
mod game_import;
mod display;
mod input;
mod key_mapping;
mod pad_layout;
mod session_menu;
mod ui_layout;
mod library_backup;
mod library_state;
mod execution;
mod resolution;
mod diagnostics;
mod resources;
mod i18n;
#[derive(Clone)]
struct LaunchOptions {
    device: i32,
    screen: Option<(u16,u16)>,
    font: i32,
    platform: i32,
    carrier: i32,
    depth: i32,
    execution: i32,
    font_resource:String,
    bank_resource:String,
}
fn profile(index: i32) -> Result<Option<quoin::device::DeviceProfile>, String> {
    let text = match index {
        1 => include_str!("../../../../QuoinHLE/assets/devices/kddi-w53s.json"),
        2 => include_str!("../../../../QuoinHLE/assets/devices/ktf-kp2100.json"),
        3 => include_str!("../../../../QuoinHLE/assets/devices/kddi-w61s.json"),
        4 => include_str!("../../../../QuoinHLE/assets/devices/kddi-w42s.json"),
        _ => return Ok(None),
    };
    quoin::device_file::from_json(&quoin::json::parse(text).map_err(|e| e.to_string())?).map(Some)
}
fn frame_image(frame: &quoin::session::Frame, preset: i32) -> slint::Image {
    let mut filtered = if preset == 0 {
        None
    } else {
        Some(frame.pixels.clone())
    };
    if let Some(pixels) = filtered.as_mut() {
        display::apply(pixels, preset);
    }
    let pixels = filtered.as_deref().unwrap_or(&frame.pixels);
    slint::Image::from_rgba8(
        slint::SharedPixelBuffer::<slint::Rgba8Pixel>::clone_from_slice(
            pixels,
            frame.width,
            frame.height,
        ),
    )
}
fn audio_level(ui: &MobileWindow) -> u32 {
    if ui.get_muted() {
        0
    } else {
        ui.get_volume().clamp(0., 100.) as u32
    }
}
fn diagnostic_rows(rows: [(&str, String, &str, bool); 6]) -> ModelRc<DiagnosticMetric> {
    ModelRc::new(VecModel::from(rows.into_iter().map(|(label,value,detail,warning)| DiagnosticMetric {
        label:i18n::text(label).into(),value:i18n::text(&value).into(),detail:i18n::text(detail).into(),warning,
    }).collect::<Vec<_>>()))
}
fn empty_diagnostic_rows() -> ModelRc<DiagnosticMetric> {
    diagnostic_rows([
        ("帧率","—".into(),"画面提交 / 秒",false),
        ("画面","—".into(),"游戏原始分辨率",false),
        ("虚拟时钟","—".into(),"游戏内部时间",false),
        ("执行轮次","—".into(),"已完成的执行轮次",false),
        ("音频输出","—".into(),"等待会话连接",false),
        ("音频欠载","—".into(),"会话累计次数",false),
    ])
}
fn session_metrics(run: &quoin::session::Shared, presentations: u32, requested: i32) -> serde_json::Value {
    let status=run.status();
    serde_json::json!({"active":status.why==quoin::session::End::Running,"paused":run.paused(),"requestedExecution":requested,
        "steps":run.guest_steps(),"presentations":presentations,"clockMs":status.clock_ms,"turns":status.turns,
        "lastTurnUs":status.emulator.as_micros() as u64,"audioRate":run.audio_rate(),"audioUnderruns":run.audio_underruns(),
        "jitBlocks":status.jit.map(|j|j.blocks),"jitInvalidations":status.jit.map(|j|j.invalidations),
        "nativeJit":status.native_jit.map(|s|serde_json::json!({"enabled":s.enabled,"capacity":s.capacity,"dualMapped":s.dual_mapped}))})
}
fn controller_settings(ui: &MobileWindow) -> serde_json::Value {
    let mut value = serde_json::from_str::<serde_json::Value>(&ui.get_pad_config()).unwrap_or_default();
    value["enabled"] = ui.get_custom_pad().into();
    value
}
fn pad_button(index: usize, key: &pad_layout::Key) -> PadKey {
    PadKey { code:pad_layout::CODES[index] as i32,label:pad_layout::LABELS[index].into(),cx:key.x,cy:key.y,scale:key.scale,alpha:key.opacity,shown:key.visible }
}
fn show_pad_layout(ui: &MobileWindow, layouts: &pad_layout::Layouts, screen: usize) {
    ui.set_pad_buttons(ModelRc::new(VecModel::from(layouts.screens[screen].iter().enumerate().map(|(i,k)|pad_button(i,k)).collect::<Vec<_>>())));
}
fn show_live_pad_layout(ui: &MobileWindow) {
    let layouts=pad_layout::Layouts::load(&controller_settings(ui));
    let keys=layouts.active(usize::from(ui.get_landscape()),ui.get_pad_layout(),ui.get_pad_scale(),ui.get_pad_opacity());
    ui.set_pad_buttons(ModelRc::new(VecModel::from(keys.iter().enumerate().map(|(i,k)|pad_button(i,k)).collect::<Vec<_>>())));
}
fn selected_pad_key(ui: &MobileWindow, layouts: &pad_layout::Layouts) {
    let i=ui.get_pad_selected().clamp(0,19) as usize;
    let key=&layouts.screens[ui.get_pad_orientation().clamp(0,1) as usize][i];
    ui.set_selected_scale(key.scale*100.);ui.set_selected_alpha(key.opacity*100.);ui.set_selected_shown(key.visible);
}
fn update_pad_button(ui: &MobileWindow, index: usize, key: &pad_layout::Key) {
    if let Some(model)=ui.get_pad_buttons().as_any().downcast_ref::<VecModel<PadKey>>() {model.set_row_data(index,pad_button(index,key));}
}
fn show_key_mapping(ui:&MobileWindow,map:Vec<i32>) {
    let keys=key_mapping::SOURCES.iter().enumerate().map(|(slot,code)| {
        let original=key_mapping::target(*code).expect("phone key in target catalog");
        let index=map.get(slot).copied().unwrap_or_else(||key_mapping::identity(slot));
        let target=&key_mapping::TARGETS[index as usize];
        MappingKey {slot:slot as i32,label:i18n::text(original.label).into(),glyph:original.glyph.into(),target:index,target_label:i18n::text(target.label).into(),target_glyph:target.glyph.into(),group:target.group,changed:index!=key_mapping::identity(slot)}
    }).collect::<Vec<_>>();
    ui.set_mapping_changed_count(keys.iter().filter(|key|key.changed).count() as i32);
    ui.set_mapping_keys(ModelRc::new(VecModel::from(keys)));
    ui.set_mapping_targets(ModelRc::new(VecModel::from(key_mapping::DISPLAY_ORDER.iter().map(|i| {
        let target=&key_mapping::TARGETS[*i];
        MappingTarget {value:*i as i32,group:target.group,label:i18n::text(target.label).into(),glyph:target.glyph.into()}
    }).collect::<Vec<_>>())));
    ui.set_key_map(ModelRc::new(VecModel::from(map)));
}
fn read_resolution(value:&serde_json::Value,fallback:resolution::Selection)->resolution::Selection {
    resolution::Selection::load(value["resolution"].as_i64(),value["customWidth"].as_i64(),value["customHeight"].as_i64(),fallback)
}
fn screen_settings(ui:&MobileWindow)->resolution::Selection {
    resolution::Selection::load(Some(ui.get_resolution() as i64),Some(ui.get_custom_width() as i64),Some(ui.get_custom_height() as i64),resolution::Selection::default())
}
fn settings(ui: &MobileWindow) -> serde_json::Value {
    serde_json::json!({"managerLayoutVersion":2,"uiDensity":ui.get_density_mode(),"controller":controller_settings(ui),"muted":ui.get_muted(),"privacy":ui.get_privacy(),"volume":ui.get_volume(),"menuOpacity":ui.get_menu_opacity(),"language":i18n::preference(ui.get_language()),"fontResource":ui.get_font_resource().to_string(),"bankResource":ui.get_bank_resource().to_string(),"theme":ui.get_theme(),"view":ui.get_library_view(),"platform":ui.get_platform(),"carrier":ui.get_carrier(),"depth":ui.get_color_depth(),"execution":ui.get_execution_mode(),"filter":ui.get_display_filter(),"smooth":ui.get_smooth(),"integer":ui.get_integer_scale(),"device":ui.get_device(),"resolution":ui.get_resolution(),"customWidth":ui.get_custom_width(),"customHeight":ui.get_custom_height(),"font":ui.get_font_region(),"rotation":ui.get_rotation(),"pad":ui.get_pad_visible(),"keys":ui.get_show_keys(),"hud":ui.get_hud(),"haptic":ui.get_pad_haptic(),"layout":ui.get_pad_layout(),"padMode":ui.get_pad_mode(),"opacity":ui.get_pad_opacity(),"scale":ui.get_pad_scale(),"mapping":ui.get_key_map().iter().collect::<Vec<_>>()})
}
fn apply_settings(ui: &MobileWindow, p: &serde_json::Value) {
    let index = |k: &str, max: i32| p[k].as_i64().unwrap_or(0).clamp(0, max as i64) as i32;
    ui.set_muted(p["muted"].as_bool().unwrap_or(false));
    ui.set_privacy(p["privacy"].as_bool().unwrap_or(true));
    ui.set_language(i18n::index(p["language"].as_str()));
    ui.set_volume(p["volume"].as_f64().unwrap_or(80.).clamp(0., 100.) as f32);
    ui.set_menu_opacity(p["menuOpacity"].as_f64().unwrap_or(75.).clamp(0.,100.) as f32);
    ui.set_theme(index("theme", 2));
    ui.set_library_view(ui_layout::library_view(p["view"].as_i64(),p["managerLayoutVersion"].as_u64()));
    ui.set_density_mode(ui_layout::density(p["uiDensity"].as_i64()));
    ui.set_device(index("device", 4));
    ui.set_execution_mode(if execution::AVAILABLE {execution::index(p["execution"].as_i64())} else {0});
    ui.set_platform(index("platform", 6));
    ui.set_carrier(index("carrier", 4));
    ui.set_color_depth(index("depth", 3));
    ui.set_display_filter(index("filter", 4));
    ui.set_smooth(p["smooth"].as_bool().unwrap_or(false));
    ui.set_integer_scale(p["integer"].as_bool().unwrap_or(false));
    let screen=read_resolution(p,resolution::Selection::default());
    ui.set_resolution(screen.mode);ui.set_custom_width(screen.width);ui.set_custom_height(screen.height);
    ui.set_font_region(index("font", 4));
    ui.set_font_resource(p["fontResource"].as_str().unwrap_or("").into());
    ui.set_bank_resource(p["bankResource"].as_str().unwrap_or("").into());
    ui.set_font_selection(0);ui.set_bank_selection(0);
    ui.set_rotation(index("rotation", 3));
    ui.set_pad_visible(p["pad"].as_bool().unwrap_or(true));
    ui.set_show_keys(p["keys"].as_bool().unwrap_or(true));
    ui.set_hud(p["hud"].as_bool().unwrap_or(true));
    ui.set_pad_haptic(p["haptic"].as_bool().unwrap_or(true));
    ui.set_pad_layout(index("layout", 2));
    ui.set_pad_scale(p["scale"].as_f64().unwrap_or(100.).clamp(80., 130.) as f32);
    ui.set_pad_opacity(p["opacity"].as_f64().unwrap_or(100.).clamp(40., 100.) as f32);
    show_key_mapping(ui,key_mapping::load(|i|p["mapping"][i].as_i64()));
    let controller=pad_layout::Layouts::load(&p["controller"]);
    ui.set_custom_pad(controller.enabled);
    ui.set_pad_config(controller.save().to_string().into());
    ui.set_pad_mode(pad_layout::display_mode(p["padMode"].as_i64(),controller.enabled));
    show_live_pad_layout(ui);
}

fn show_resources(ui:&MobileWindow,catalog:&resources::Catalog) {
    for kind in [resources::Kind::Font,resources::Kind::Bank] {
        let selected=if kind==resources::Kind::Font {ui.get_font_resource()}else{ui.get_bank_resource()};
        let list=catalog.list(kind);
        let index=list.iter().position(|item|item.id==selected.as_str()).map(|i|i+1).unwrap_or(0);
        let options=ModelRc::new(VecModel::from(std::iter::once(i18n::text(if kind==resources::Kind::Font {"内置区域字库"}else{"内置声效库"}).into()).chain(list.iter().map(|item|format!("{} · {:.1} MiB",item.name,item.bytes as f64/1048576.).into())).collect::<Vec<slint::SharedString>>()));
        if kind==resources::Kind::Font {ui.set_font_options(options);ui.set_font_selection(index as i32);if index==0 {ui.set_font_resource("".into());}}
        else {ui.set_bank_options(options);ui.set_bank_selection(index as i32);if index==0 {ui.set_bank_resource("".into());}}
    }
}
fn select_ui_language(ui:&MobileWindow) {
    #[cfg(target_os="android")]let system=android_host::system_locale();
    #[cfg(not(target_os="android"))]let system=std::env::var("LC_ALL").or_else(|_|std::env::var("LANG")).unwrap_or_else(|_|"en".into());
    let locale=i18n::resolve(ui.get_language(),&system);i18n::set(locale);
    if let Err(error)=slint::select_bundled_translation(locale){eprintln!("Interface translation unavailable: {error}");}
    #[cfg(target_os="android")]android_host::set_language(locale);
    ui.set_diagnostic_metrics(empty_diagnostic_rows());
    show_key_mapping(ui,ui.get_key_map().iter().collect());
}
fn save_resource_selection(ui:&MobileWindow,catalog:&resources::Catalog) {
    let id=|kind,index:i32|catalog.list(kind).get(index.saturating_sub(1) as usize).filter(|_|index>0).map(|item|item.id.as_str()).unwrap_or("");
    ui.set_font_resource(id(resources::Kind::Font,ui.get_font_selection()).into());
    ui.set_bank_resource(id(resources::Kind::Bank,ui.get_bank_selection()).into());
}

enum Command {
    Scan,
    Backup,
    DiscardRecovery,
    Restore(PathBuf),
    Import(String),
    Start(PathBuf, LaunchOptions),
    Stop,
    Quit,
    Delete(Vec<PathBuf>),
    UndoDelete,
    EmptyTrash,
    ExportSelected(Vec<PathBuf>),
    Screenshot(Vec<u8>, u32, u32),
    ImportResource(PathBuf,resources::Kind,String),
    RemoveResource(resources::Kind,String),
}
enum Reply {
    Library(Vec<quoin::library::Entry>),
    Started(Arc<quoin::session::Shared>, bool, String, i32),
    Status(String, String),
    Failure(&'static str, String),
    Ended,
    BackupReady,
    ScreenshotReady,
    ExportReady,
    Resources(resources::Catalog,String),
}
fn worker(
    root: PathBuf,
    rx: mpsc::Receiver<Command>,
    tx: mpsc::Sender<Reply>,
    gain: Arc<AtomicU32>,
    log: diagnostics::Log,
) {
    let mut entries: Vec<quoin::library::Entry> = Vec::new();
    let mut guest: Option<quoin::session::Guest> = None;
    let mut audio = None;
    while let Ok(command) = rx.recv() {
        match command {
            Command::ImportResource(source,kind,name)=>{
                let home=root.parent().unwrap();
                let result=resources::import(home,&source,kind,&name);
                if source.parent().and_then(|p|p.canonicalize().ok())==home.join("resource-inbox").canonicalize().ok() {
                    let _=std::fs::remove_file(&source);let _=std::fs::remove_file(source.with_extension("name"));
                }
                match result {Ok(list)=>{let _=tx.send(Reply::Resources(list,"资源已导入；选择后在下次启动生效".into()));},Err(error)=>{let _=tx.send(Reply::Failure("resource",error));}}
            }
            Command::RemoveResource(kind,id)=>{
                match resources::remove(root.parent().unwrap(),kind,&id){Ok(list)=>{let _=tx.send(Reply::Resources(list,"资源已移除，已恢复使用内置资源".into()));},Err(error)=>{let _=tx.send(Reply::Failure("resource",error));}}
            }
            Command::ExportSelected(paths) => {
                if guest.is_some() {
                    let _ = tx.send(Reply::Status(
                        "Session active".into(),
                        "请先退出游戏再导出".into(),
                    ));
                    continue;
                }
                let paths: Vec<_> = paths
                    .into_iter()
                    .filter(|p| entries.iter().any(|e| e.mod_path == *p))
                    .collect();
                match library_backup::export_selected(
                    &root,
                    &root.parent().unwrap().join("quoin-games-export.zip"),
                    &paths,
                ) {
                    Ok(()) => {
                        let _ = tx.send(Reply::ExportReady);
                    }
                    Err(e) => {
                        let _ = tx.send(Reply::Status(e, "导出所选应用失败".into()));
                    }
                }
            }
            Command::Screenshot(pixels, width, height) => {
                let path = root.parent().unwrap().join("quoin-screenshot.png");
                let result = (|| -> Result<(), String> {
                    let file = std::fs::File::create(path).map_err(|e| e.to_string())?;
                    let mut encoder = png::Encoder::new(file, width, height);
                    encoder.set_color(png::ColorType::Rgba);
                    encoder.set_depth(png::BitDepth::Eight);
                    encoder
                        .write_header()
                        .map_err(|e| e.to_string())?
                        .write_image_data(&pixels)
                        .map_err(|e| e.to_string())
                })();
                if result.is_ok() {
                    let _ = tx.send(Reply::ScreenshotReady);
                } else {
                    let _ = tx.send(Reply::Status(result.err().unwrap(), "截图失败".into()));
                }
            }
            Command::Delete(_) | Command::UndoDelete | Command::EmptyTrash if guest.is_some() => {
                let _ = tx.send(Reply::Status(
                    "Session active".into(),
                    "请先退出游戏再管理应用".into(),
                ));
            }
            Command::Delete(paths) => {
                let result = library_state::trash(&root, &paths, &entries);
                let message = result.unwrap_or_else(|e| e);
                let _ = tx.send(Reply::Status(message.clone(), message));
                entries = quoin::library::scan(&root);
                let _ = tx.send(Reply::Library(entries.clone()));
            }
            Command::UndoDelete => {
                let message = library_state::undo(&root).unwrap_or_else(|e| e);
                let _ = tx.send(Reply::Status(message.clone(), message));
                entries = quoin::library::scan(&root);
                let _ = tx.send(Reply::Library(entries.clone()));
            }
            Command::EmptyTrash => {
                let message = library_state::empty(&root).unwrap_or_else(|e| e);
                let _ = tx.send(Reply::Status(message.clone(), message));
            }
            Command::DiscardRecovery => {
                let recovery = root.with_extension("before-restore");
                let result = if recovery.is_symlink() {
                    Err("Linked recovery directory".into())
                } else if recovery.is_dir() {
                    std::fs::remove_dir_all(&recovery).map_err(|e| e.to_string())
                } else {
                    Ok(())
                };
                let _ = tx.send(Reply::Status(
                    result.clone().err().unwrap_or_default(),
                    if result.is_ok() {
                        "恢复副本已清理".into()
                    } else {
                        "恢复副本清理失败".into()
                    },
                ));
            }
            Command::Backup => {
                if guest.is_some() {
                    let _ = tx.send(Reply::Status(
                        "Stop the session first".into(),
                        "请先退出游戏再备份".into(),
                    ));
                    continue;
                }
                match library_backup::export(
                    &root,
                    &root.parent().unwrap().join("quoin-library-backup.zip"),
                ) {
                    Ok(()) => {
                        let _ = tx.send(Reply::BackupReady);
                    }
                    Err(e) => {
                        let _ = tx.send(Reply::Status(e, "备份失败，游戏库未更改".into()));
                    }
                }
            }
            Command::Restore(path) => {
                if guest.is_some() {
                    let _ = tx.send(Reply::Status(
                        "Stop the session first".into(),
                        "请先退出游戏再恢复".into(),
                    ));
                    continue;
                }
                let result = library_backup::restore(&root, &path);
                let _ = std::fs::remove_file(path);
                let _ = tx.send(Reply::Status(
                    result.clone().err().unwrap_or_default(),
                    if result.is_ok() {
                        "游戏库已恢复，原库保留为恢复副本".into()
                    } else {
                        "恢复失败，原游戏库已保留".into()
                    },
                ));
                entries = quoin::library::scan(&root);
                let _ = tx.send(Reply::Library(entries.clone()));
            }
            Command::Scan => {
                entries = quoin::library::scan(&root);
                let _ = tx.send(Reply::Library(entries.clone()));
            }
            Command::Import(path) => {
                let result = game_import::import(std::path::Path::new(&path), &root);
                if std::path::Path::new(&path).parent()
                    == root.parent().map(|p| p.join("inbox")).as_deref()
                {
                    if std::fs::symlink_metadata(&path).map(|m|m.file_type().is_dir()).unwrap_or(false){let _=std::fs::remove_dir_all(&path);}else{let _=std::fs::remove_file(&path);}
                }
                let ok = result
                    .iter()
                    .filter(|v| v["installed"].as_bool() == Some(true))
                    .count();
                let safe = i18n::render("已导入 {0} 项，跳过或失败 {1} 项",&[ok.to_string(),(result.len()-ok).to_string()]);
                let _ = tx.send(Reply::Status(
                    serde_json::to_string(&result).unwrap_or_default(),
                    safe,
                ));
                entries = quoin::library::scan(&root);
                let _ = tx.send(Reply::Library(entries.clone()));
            }
            Command::Start(path, options) => {
                if guest.is_some() {
                    continue;
                }
                let Some(entry) = entries.iter().find(|entry| entry.mod_path == path) else {
                    let _ = tx.send(Reply::Status(
                        "Selected game no longer exists".into(),
                        "游戏库已变化，请刷新后重试".into(),
                    ));
                    continue;
                };
                let session=log.next_session();
                let boot_began=Instant::now();
                log.record("info","launch",format!("session={session} requested={} device={} resolution={:?} platform={} carrier={} font={}",options.execution,options.device,options.screen,options.platform,options.carrier,options.font));
                log.persist();
                let resolve=|kind,id:&str|->Result<Option<PathBuf>,String>{if id.is_empty(){Ok(None)}else{resources::path(root.parent().unwrap(),kind,id).map(Some).ok_or_else(||"所选资源已不存在，请重新选择或恢复内置资源".into())}};
                let (font_path,bank_path)=match resolve(resources::Kind::Font,&options.font_resource).and_then(|f|resolve(resources::Kind::Bank,&options.bank_resource).map(|b|(f,b))) {Ok(paths)=>paths,Err(error)=>{let _=tx.send(Reply::Failure("resource",error));let _=tx.send(Reply::Ended);continue;}};
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    let mut device = profile(options.device)?;
                    if options.depth > 0 {
                        device
                            .get_or_insert_with(quoin::device::DeviceProfile::standard)
                            .color_depth = match options.depth {
                            1 => 16,
                            2 => 32,
                            _ => 8,
                        };
                    }
                    let screen = options.screen.or(entry.screen);
                    quoin::library::boot_at_with_spec_with(
                        entry,
                        screen,
                        device.as_ref(),
                        match options.platform {
                            1 => Some("classic-1.1"),
                            2 => Some("classic-1.2.3"),
                            3 => Some("classic-2.0"),
                            4 => Some("classic-3.1.2"),
                            5 => Some("classic-4.0.2"),
                            6 => Some("mp-7.12.5"),
                            _ => match options.device {
                                1 | 3 | 4 => Some("classic-3.1.2"),
                                2 => Some("classic-1.2.3"),
                                _ => None,
                            },
                        },
                        match options.carrier {
                            1 => Some("generic"),
                            2 => Some("kddi"),
                            3 => Some("ktf"),
                            4 => Some("zeebo"),
                            _ => match options.device {
                                1 | 3 | 4 => Some("kddi"),
                                2 => Some("ktf"),
                                _ => None,
                            },
                        },
                        |rt| {
                            #[cfg(debug_assertions)]
                            rt.enable_gl_draw_log(128);
                            if let Some(message) = execution::configure(&mut rt.cpu, options.execution) {
                                let _ = tx.send(Reply::Status(message.into(), message.into()));
                            }
                            rt.jit_compile_budget = execution::compile_budget(&rt.cpu);
                            log.record("info","boot",format!("before module load: engine={} native={:?} quota={:?}",rt.cpu.backend_name(),rt.cpu.native_jit_status(),rt.jit_compile_budget));
                            log.persist();
                            use quoin_ui_fonts::Region;
                            let region = match options.font {
                                1 => Some(Region::Chinese),
                                2 => Some(Region::English),
                                3 => Some(Region::Japanese),
                                4 => Some(Region::Korean),
                                _ => None,
                            };
                            resources::install_font(rt,font_path.as_deref(),region)
                        },
                    )
                }))
                .unwrap_or_else(|_| Err("Core startup failed".into()));
                match result {
                    Ok(rt) => {
                        log.record("info","boot",format!("ready in {} ms: steps={} hle={} blocks={:?}",boot_began.elapsed().as_millis(),rt.cpu.steps,rt.cpu.hle_calls,rt.cpu.jit_cached_blocks()));
                        let engine=execution::label(rt.cpu.native_jit_status(),rt.cpu.jit_cached_blocks().map(|n|n as u32));
                        let rate =
                            quoin_host_audio::default_rate().unwrap_or(quoin::session::AUDIO_RATE);
                        let run = quoin::session::Guest::start_with_latency(
                            rt,
                            bank_path.map(quoin::session::Sound::File).unwrap_or(quoin::session::Sound::BuiltIn),
                            quoin::audio::AudioBackend::Rust,
                            None,
                            quoin::screen::Format::Rgba8888,
                            rate,
                            rate / 10,
                        );
                        run.shared.set_jit_monitoring(true);
                        #[cfg(target_os = "android")]
                        {
                            *ANDROID_SESSION.lock().unwrap() = Some(Arc::downgrade(&run.shared));
                            if ANDROID_BACKGROUND.load(std::sync::atomic::Ordering::Relaxed) {
                                run.shared.set_paused(true);
                            }
                        }
                        let pull = run.shared.clone();
                        let output_gain = gain.clone();
                        let output = quoin_host_audio::open(rate, move |samples| {
                            if pull.paused() || pull.cancelled() {
                                samples.fill(0.);
                                return;
                            }
                            pull.audio_pull(samples);
                            let gain = output_gain.load(Ordering::Relaxed) as f32 / 100.;
                            for sample in samples {
                                *sample *= gain;
                            }
                        });
                        audio=match output {Ok(stream)=>Some(stream),Err(error)=>{log.record("error","audio",error.to_string());log.persist();None}};
                        log.record("info","audio",format!("connected={} rate={rate} prefillFrames={}",audio.is_some(),rate/10));
                        let _ = tx.send(Reply::Started(run.shared.clone(), audio.is_some(), engine, options.execution));
                        guest = Some(run);
                    }
                    Err(error) => {
                        log.record("error","boot",format!("failed after {} ms: {error}",boot_began.elapsed().as_millis()));log.persist();
                        let _ = tx.send(Reply::Failure("boot",error));
                        let _ = tx.send(Reply::Ended);
                    }
                }
            }
            Command::Stop | Command::Quit => {
                audio.take();
                if let Some(run) = guest.take() {
                    run.shared.cancel();
                    let finished=run.finish();
                    let cpu=&finished.rt.cpu;
                    log.record("info","session",format!("ended: reason={:?} clockMs={} steps={} hle={} blocks={:?}",finished.why,finished.rt.clock_ms,cpu.steps,cpu.hle_calls,cpu.jit_cached_blocks()));
                    log.record("info","graphics",finished.rt.gl.diagnostic_state());
                    #[cfg(debug_assertions)]
                    {
                        if finished.why == quoin::session::End::Cancelled {
                            if let Some(report) = finished.rt.debug_report() {
                                log.record("info", "debug-context", report);
                            }
                        }
                        if let Some(draws) = finished.rt.gl_draw_log() {
                            log.record("info", "gl-trace", format!("draws={} retained={}", draws.total(), draws.rows().len()));
                            for row in draws.rows() {
                                log.record("info", "gl-draw", row);
                            }
                        }
                    }
                    let (capacity,available,largest)=cpu.mem.heap_ram_stats();
                    log.record("info","heap",format!("capacity={capacity} available={available} largest={largest} failures={} max_refused={}",cpu.mem.alloc_fails,cpu.mem.alloc_fail_max));
                    if let Some(error)=finished.error.as_ref().filter(|_|finished.why!=quoin::session::End::Cancelled) {
                        log.record("error","guest",error);
                        let (pc,regs,cpsr,thumb)=if let Some(crash)=finished.rt.crash.as_ref(){(crash.pc,&crash.regs,crash.cpsr,crash.thumb)}else{(cpu.pc,&cpu.r,cpu.cpsr,cpu.cpsr & quoin::cpu::FLAG_T != 0)};
                        let instruction=if thumb{cpu.mem.read_u16(pc).ok()}else{cpu.mem.read_u32(pc).ok()}.map(|word|format!("{word:#010x}"));
                        log.record("error","cpu",format!("faultSnapshot={} pc={pc:#010x} mode={} instruction={instruction:?} cpsr={cpsr:#010x} lastFaultAddress={:?}",finished.rt.crash.is_some(),if thumb{"Thumb"}else{"ARM"},finished.rt.last_fault));
                        log.record("error","registers",regs.iter().enumerate().map(|(i,r)|format!("r{i}={r:#010x}")).collect::<Vec<_>>().join(" "));
                        log.record("error","fault-context",finished.rt.fault_context_report());
                        let calls=finished.rt.hle.calls();
                        for call in calls.iter().rev().take(64).rev(){log.record("info","hle-tail",format!("{} id={:#x} this={:#010x} args={:08x?} retval={:#010x} steps={}",call.label,call.id,call.this,call.args.as_slice(),call.retval,call.steps));}
                        let _=tx.send(Reply::Failure("guest",error.clone()));
                    }
                    log.persist();
                }
                let _ = tx.send(Reply::Ended);
                if matches!(command, Command::Quit) {
                    break;
                }
            }
        }
    }
}
fn data_root() -> PathBuf {
    if let Some(path) = std::env::var_os("QUOIN_MOBILE_HOME") {
        return path.into();
    }
    std::env::var_os("LOCALAPPDATA")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir)
        .join("QuoinMobile")
}
pub fn run(root: Option<PathBuf>) -> Result<(), Box<dyn std::error::Error>> {
    let root = root.unwrap_or_else(data_root);
    std::fs::create_dir_all(root.join("games/mod"))?;
    std::fs::create_dir_all(root.join("games/mif"))?;
    let settings_path = root.join("settings.json");
    let prefs: serde_json::Value = std::fs::read(&settings_path)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default();
    let ui = MobileWindow::new()?;
    ui.set_diagnostic_metrics(empty_diagnostic_rows());
    ui.set_jit_available(execution::AVAILABLE);
    ui.set_native_picker(cfg!(target_os = "android"));
    apply_settings(&ui, &prefs);
    select_ui_language(&ui);
    let resource_catalog=Rc::new(RefCell::new(resources::scan(&root)));
    show_resources(&ui,&resource_catalog.borrow());
    let gain = Arc::new(AtomicU32::new(audio_level(&ui)));
    let worker_gain = gain.clone();
    let metadata_path = root.join("library-metadata.json");
    let metadata = Rc::new(RefCell::new(library_state::load(&metadata_path)));
    let details_path: Rc<RefCell<Option<PathBuf>>> = Rc::default();
    let selected: Rc<RefCell<BTreeSet<PathBuf>>> = Rc::default();
    let model_dirty = Rc::new(std::cell::Cell::new(true));
    let logs=diagnostics::Log::new(root.join("quoin-runtime-log.json"),ui.get_privacy());
    #[cfg(target_os="android")]
    let _capture=match diagnostics::capture(logs.clone()) {Ok(capture)=>Some(capture),Err(error)=>{logs.record("warn","capture",format!("core stdout/stderr unavailable: {error}"));None}};
    logs.record("info","frontend",format!("version={} arch={} nativeJitAvailable={} compileBudget={}",env!("CARGO_PKG_VERSION"),std::env::consts::ARCH,execution::AVAILABLE,execution::TURN_COMPILE_BUDGET));
    if let Some(previous)=logs.previous(){
        let errors=previous["entries"].as_array().into_iter().flatten().filter(|r|r["level"]=="error").rev().take(3).collect::<Vec<_>>();
        for error in errors.into_iter().rev(){if let Some(message)=error["message"].as_str(){logs.record("warn","previous",format!("上次运行: {message}"));}}
    }
    let privacy_mode = Rc::new(std::cell::Cell::new(ui.get_privacy()));
    let last_frame: Rc<RefCell<Option<quoin::session::Frame>>> = Rc::default();
    let audio_online = std::cell::Cell::new(false);
    let stats_at = std::cell::Cell::new(Instant::now());
    let stats_presentations = std::cell::Cell::new(0u32);
    #[cfg(debug_assertions)]
    let metrics_at = std::cell::Cell::new(Instant::now());
    let pending: Rc<RefCell<Option<PathBuf>>> = Rc::default();
    let (tx, rx) = mpsc::channel();
    let (reply_tx, reply_rx) = mpsc::channel();
    let worker_root = root.join("games");
    let worker_log=logs.clone();
    let join = std::thread::spawn(move || {
        let report = reply_tx.clone();
        if std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            worker(worker_root, rx, reply_tx, worker_gain,worker_log.clone())
        }))
        .is_err()
        {
            worker_log.record("error","worker","Session service stopped unexpectedly; inspect preceding panic/core messages");worker_log.persist();
            let _ = report.send(Reply::Failure("worker","运行服务异常，请重启应用并导出日志".into()));
            let _ = report.send(Reply::Ended);
        }
    });
    let shared: Rc<RefCell<Option<Arc<quoin::session::Shared>>>> = Rc::default();
    let held = Rc::new(RefCell::new(input::Holds::default()));
    let entries: Rc<RefCell<Vec<quoin::library::Entry>>> = Rc::default();
    let visible: Rc<RefCell<Vec<usize>>> = Rc::default();
    let busy = Rc::new(std::cell::Cell::new(false));
    {
        let weak=ui.as_weak();let tx=tx.clone();let busy=busy.clone();
        ui.on_resource_action(move |action| {
            let Some(ui)=weak.upgrade() else{return;};
            if busy.get(){return;}
            if action==2 || action==3 {
                #[cfg(target_os="android")]android_host::pick_resource(action-2);
                #[cfg(not(target_os="android"))]{
                    let kind=resources::Kind::from_index(action-2);
                    let picker=rfd::FileDialog::new().add_filter(if action==2 {"字体"}else{"声效库"},if action==2 {&["bbf","ttf","otf","ttc"][..]}else{&["sf2"][..]});
                    if let Some(path)=picker.pick_file(){let name=path.file_name().unwrap_or_default().to_string_lossy().into_owned();busy.set(true);let _=tx.send(Command::ImportResource(path,kind,name));}
                }
            }else if action==4 || action==5 {
                let kind=resources::Kind::from_index(action-4);
                let id=if kind==resources::Kind::Font{ui.get_font_resource()}else{ui.get_bank_resource()};
                if !id.is_empty(){busy.set(true);let _=tx.send(Command::RemoveResource(kind,id.to_string()));}
            }
        });
    }
    {
        let tx = tx.clone();
        ui.on_refresh(move || {
            let _ = tx.send(Command::Scan);
        });
    }
    #[cfg(target_os = "android")]
    ui.on_import_game(|_| android_host::pick());
    #[cfg(not(target_os = "android"))]
    {
        let tx = tx.clone();
        let weak = ui.as_weak();
        let busy = busy.clone();
        ui.on_import_game(move |path| {
            if busy.replace(true) {
                return;
            }
            if let Some(ui) = weak.upgrade() {
                ui.set_status("Importing package…".into());
            }
            #[cfg(not(target_os = "android"))]
            if path.trim().is_empty() {
                let tx = tx.clone();
                std::thread::spawn(move || {
                    if let Some(paths) = rfd::FileDialog::new()
                        .add_filter("Game ZIP", &["zip"])
                        .pick_files()
                    {
                        for path in paths.into_iter().take(32) {
                            let _ = tx.send(Command::Import(path.to_string_lossy().into_owned()));
                        }
                    }
                    let _ = tx.send(Command::Scan);
                });
            } else {
                let _ = tx.send(Command::Import(path.to_string()));
            }
        });
    }
    {
        let tx = tx.clone();
        let weak = ui.as_weak();
        let visible = visible.clone();
        let entries = entries.clone();
        let busy = busy.clone();
        let pending = pending.clone();
        let metadata = metadata.clone();
        let logs = logs.clone();
        ui.on_launch(move |index| {
            if busy.replace(true) {
                return;
            }
            if let (Some(ui), Some(&actual)) =
                (weak.upgrade(), visible.borrow().get(index as usize))
            {
                ui.set_game_icon(ui.get_games().row_data(index as usize).map(|game|game.icon).unwrap_or_default());
                ui.set_game_title(
                    entries.borrow()[actual]
                        .app_name
                        .clone()
                        .unwrap_or_else(|| entries.borrow()[actual].title.clone())
                        .into(),
                );
                ui.set_status("Starting session…".into());
                let path = entries.borrow()[actual].mod_path.clone();
                *pending.borrow_mut() = Some(path.clone());
                let value = metadata.borrow();
                let config = &value[path.to_string_lossy().as_ref()]["config"];
                let selected_execution=execution::selected(ui.get_execution_mode(),config["enabled"].as_bool().unwrap_or(false),config["execution"].as_i64());
                logs.record("info","engine",format!("selection default={} applicationOverrideEnabled={} applicationExecution={:?} effective={} applies=next-session",ui.get_execution_mode(),config["enabled"].as_bool().unwrap_or(false),config["execution"].as_i64(),selected_execution));
                ui.set_session_execution(selected_execution);ui.set_has_session(false);
                ui.set_cpu_engine(i18n::text("正在初始化").into());ui.set_jit_detail(i18n::text("后端选择将在模块初始化前应用").into());
                ui.set_runtime_info(i18n::text("正在初始化会话，诊断日志会记录启动阶段").into());ui.set_diagnostic_metrics(empty_diagnostic_rows());
                let setting = |key: &str, fallback: i32, max: i32| {
                    if config["enabled"].as_bool().unwrap_or(false) {
                        config[key]
                            .as_i64()
                            .unwrap_or(fallback as i64)
                            .clamp(0, max as i64) as i32
                    } else {
                        fallback
                    }
                };
                let _ = tx.send(Command::Start(
                    path,
                    LaunchOptions {
                        device: setting("device", ui.get_device(), 4),
                        platform: ui.get_platform(),
                        carrier: ui.get_carrier(),
                        depth: ui.get_color_depth(),
                        screen: if config["enabled"].as_bool().unwrap_or(false) {read_resolution(config,screen_settings(&ui))} else {screen_settings(&ui)}.screen(),
                        font: setting("font", ui.get_font_region(), 4),
                        execution: selected_execution,
                        font_resource:ui.get_font_resource().to_string(),
                        bank_resource:ui.get_bank_resource().to_string(),
                    },
                ));
            } else {
                busy.set(false);
            }
        });
    }
    {
        let shared = shared.clone();
        let held = held.clone();
        let weak = ui.as_weak();
        ui.on_key_edge(move |slot, down, owner| {
            if let (Some(run), Some(ui)) = (shared.borrow().as_ref(), weak.upgrade()) {
                if owner < 0 {
                    for guest in held.borrow_mut().cancel_touch(slot as u32){run.release(guest);}
                    return;
                }
                let source=input::slot(slot as u32,owner as u32);
                if down && !run.paused() && !ui.get_session_menu() && !ui.get_pad_editing() && !ui.get_key_mapping_open() && ui.get_confirm_action().is_empty() && !ui.get_run_settings() && !ui.get_run_diagnostics() {
                    let key = slot as u32;
                    let mapping = ui.get_key_map();
                    let Some(mapped)=key_mapping::mapped(key,|i|mapping.row_data(i)) else {return;};
                    let guest = input::rotate(mapped, ui.get_rotation());
                    if held.borrow_mut().press(source, guest) {
                        run.press(guest);
                        #[cfg(target_os = "android")]
                        if owner>0 && owner<65536 && ui.get_pad_haptic(){android_host::haptic();}
                    }
                } else if let Some(code) = held.borrow_mut().release(source) {
                    run.release(code);
                }
            }
        });
    }
    {
        let weak = ui.as_weak();
        let shared = shared.clone();
        let held = held.clone();
        ui.on_pause_game(move || {
            if let Some(ui) = weak.upgrade() {
                release(&shared, &held);
                let paused = !ui.get_paused();
                ui.set_paused(paused);
                if let Some(run)=shared.borrow().as_ref(){run.set_paused(paused);}
            }
        });
    }
    {
        let tx = tx.clone();
        let shared = shared.clone();
        let held = held.clone();
        let weak = ui.as_weak();
        ui.on_stop_game(move || {
            release(&shared, &held);
            if let Some(ui)=weak.upgrade(){ui.set_status(i18n::text("正在退出会话…").into());}
            let _ = tx.send(Command::Stop);
        });
    }
    {
        let weak=ui.as_weak();let shared=shared.clone();let held=held.clone();
        ui.on_session_action(move|action| {
            let Some(ui)=weak.upgrade() else{return};
            if !ui.get_playing() || ui.get_pad_editing() || ui.get_key_mapping_open(){return;}
            let paused=shared.borrow().as_ref().map(|run|run.paused()).unwrap_or(ui.get_paused());
            ui.set_paused(paused);
            let Some(decision)=session_menu::decide(action,ui.get_session_menu(),paused) else{return};
            release(&shared,&held);
            if let Some(paused)=decision.pause {
                ui.set_paused(paused);
                if let Some(run)=shared.borrow().as_ref(){run.set_paused(paused);}
            }
            ui.set_session_menu(decision.open);
            match decision.operation {
                session_menu::Operation::None => {},
                session_menu::Operation::Rotate => ui.invoke_rotate_game(),
                session_menu::Operation::Screenshot => ui.invoke_screenshot(),
                session_menu::Operation::EditPad => ui.invoke_pad_action(0,0),
                session_menu::Operation::Settings => ui.set_run_settings(true),
                session_menu::Operation::Diagnostics => ui.set_run_diagnostics(true),
                session_menu::Operation::Exit => ui.set_confirm_action("exit".into()),
                session_menu::Operation::SavePreferences => ui.invoke_save_settings(),
            }
        });
    }
    {
        let weak=ui.as_weak();
        ui.on_navigate_back(move||{
            let Some(ui)=weak.upgrade() else{return};
            if ui.get_pad_editing(){if ui.get_pad_panel()!=0{ui.set_pad_panel(0);}else{ui.invoke_pad_action(2,0);}}
            else if ui.get_key_mapping_open(){if ui.get_mapping_selected()>=0 {ui.set_mapping_selected(-1);}else{ui.set_key_mapping_open(false);}}
            else if !ui.get_confirm_action().is_empty(){
                let target=if ui.get_confirm_action()=="choice"{ui.get_choice_return()}else{"".into()};ui.set_confirm_action(target);
            }
            else if ui.get_session_menu(){ui.invoke_session_action(1);}
            else if ui.get_run_settings() || ui.get_run_diagnostics(){ui.set_run_settings(false);ui.set_run_diagnostics(false);}
            else if ui.get_playing(){ui.invoke_session_action(0);}
            else if ui.get_page()!=0{ui.set_page(0);}
            else {#[cfg(target_os="android")]android_host::close();}
        });
        #[cfg(not(target_os="android"))]
        let weak=ui.as_weak();
        ui.on_navigation_key(move|text,down|{
            let back:slint::SharedString=slint::platform::Key::Back.into();
            if text!=back{return false;}
            if !down {
                #[cfg(target_os="android")]ANDROID_BACK.store(true,Ordering::Relaxed);
                #[cfg(not(target_os="android"))]if let Some(ui)=weak.upgrade(){ui.invoke_navigate_back();}
            }
            true
        });
    }
    {
        let weak = ui.as_weak();
        let settings_path = settings_path.clone();
        let gain = gain.clone();
        let logs = logs.clone();
        let privacy_mode = privacy_mode.clone();
        let shared = shared.clone();
        let held = held.clone();
        let last_frame = last_frame.clone();
        let resource_catalog=resource_catalog.clone();
        let filter_choice = std::cell::Cell::new(ui.get_display_filter());
        let language_choice=std::cell::Cell::new(ui.get_language());
        ui.on_save_settings(move || {
            if let Some(ui) = weak.upgrade() {
                if language_choice.replace(ui.get_language())!=ui.get_language(){select_ui_language(&ui);show_resources(&ui,&resource_catalog.borrow());}
                save_resource_selection(&ui,&resource_catalog.borrow());
                gain.store(audio_level(&ui), Ordering::Relaxed);
                if filter_choice.replace(ui.get_display_filter()) != ui.get_display_filter() {
                    if let Some(frame) = last_frame.borrow().as_ref() {
                        ui.set_frame(frame_image(frame, ui.get_display_filter()));
                    }
                }
                if privacy_mode.replace(ui.get_privacy()) != ui.get_privacy() {
                    logs.set_privacy(ui.get_privacy());
                    ui.set_log_text("".into());
                    ui.set_log_count(0);
                    ui.set_status(i18n::text("日志已清空，隐私模式已切换").into());
                }
                release(&shared, &held);
                if library_state::save(&settings_path, &settings(&ui)).is_err() {
                    ui.set_status(i18n::text("偏好保存失败，仅本次生效").into());
                }
            }
        });
    }
    {
        let weak = ui.as_weak();
        let report_path = root.join("quoin-diagnostics.json");
        let entries = entries.clone();
        let logs = logs.clone();
        let held=held.clone();
        let shared=shared.clone();
        let last_frame=last_frame.clone();
        ui.on_export_diagnostics(move||{
            if let Some(ui)=weak.upgrade(){
                let (presses,releases,owners)=held.borrow().counts();
                let metrics=ui.get_diagnostic_metrics().iter().map(|m|serde_json::json!({"label":m.label.to_string(),"value":m.value.to_string(),"detail":m.detail.to_string(),"warning":m.warning})).collect::<Vec<_>>();
                let report=serde_json::json!({"schema":3,"defaultExecution":ui.get_execution_mode(),"requestedExecution":ui.get_session_execution(),"session":shared.borrow().as_ref().map(|run|session_metrics(run,last_frame.borrow().as_ref().map(|f|f.presentations).unwrap_or(0),ui.get_session_execution())),"jitDetail":ui.get_jit_detail().to_string(),"input":{"presses":presses,"releases":releases,"owners":owners},"frontend":"slint","version":env!("CARGO_PKG_VERSION"),"privacyFiltered":ui.get_privacy(),"applications":entries.borrow().len(),"muted":ui.get_muted(),"runtime":ui.get_runtime_info().to_string(),"engine":ui.get_cpu_engine().to_string(),"hasSession":ui.get_has_session(),"metrics":metrics,"logs":logs.entries(),"previousRun":logs.previous(),"status":if ui.get_privacy(){diagnostics::redact(&ui.get_status())}else{ui.get_status().to_string().chars().take(4096).collect()}});
                if std::fs::write(&report_path,report.to_string()).is_ok(){
                    #[cfg(target_os="android")] android_host::export();
                    ui.set_status(i18n::text("诊断文件已准备好").into());
                }else{ui.set_status(i18n::text("无法写入诊断文件").into());}
            }
        });
    }
    {
        let tx = tx.clone();
        let busy = busy.clone();
        ui.on_backup_library(move || {
            if !busy.replace(true) {
                let _ = tx.send(Command::Backup);
            }
        });
    }
    {
        let tx = tx.clone();
        ui.on_discard_recovery(move || {
            let _ = tx.send(Command::DiscardRecovery);
        });
    }
    {
        let tx = tx.clone();
        let selected = selected.clone();
        let busy = busy.clone();
        ui.on_export_selected(move || {
            if !busy.replace(true) {
                let _ = tx.send(Command::ExportSelected(
                    selected.borrow().iter().cloned().collect(),
                ));
            }
        });
    }
    ui.on_restore_library(|| {
        #[cfg(target_os = "android")]
        android_host::restore();
    });

    {
        let weak = ui.as_weak();
        let entries = entries.clone();
        let visible = visible.clone();
        let metadata = metadata.clone();
        let metadata_path = metadata_path.clone();
        let model_dirty = model_dirty.clone();
        ui.on_toggle_favorite(move |index| {
            if let Some(&actual) = visible.borrow().get(index as usize) {
                let path = entries.borrow()[actual]
                    .mod_path
                    .to_string_lossy()
                    .into_owned();
                let old = metadata.borrow()[&path]["favorite"]
                    .as_bool()
                    .unwrap_or(false);
                metadata.borrow_mut()[&path]["favorite"] = serde_json::json!(!old);
                model_dirty.set(true);
                if library_state::save(&metadata_path, &metadata.borrow()).is_err() {
                    if let Some(ui) = weak.upgrade() {
                        ui.set_status(i18n::text("收藏保存失败，仅本次生效").into());
                    }
                }
            }
        });
    }
    {
        let entries = entries.clone();
        let visible = visible.clone();
        let selected = selected.clone();
        let dirty = model_dirty.clone();
        ui.on_select_game(move |index| {
            if let Some(&actual) = visible.borrow().get(index as usize) {
                let path = entries.borrow()[actual].mod_path.clone();
                if !selected.borrow_mut().remove(&path) {
                    selected.borrow_mut().insert(path);
                }
                dirty.set(true);
            }
        });
    }
    {
        let entries = entries.clone();
        let visible = visible.clone();
        let selected = selected.clone();
        let dirty = model_dirty.clone();
        ui.on_select_all(move || {
            for &i in visible.borrow().iter() {
                selected
                    .borrow_mut()
                    .insert(entries.borrow()[i].mod_path.clone());
            }
            dirty.set(true);
        });
    }
    {
        let tx = tx.clone();
        let selected = selected.clone();
        let busy = busy.clone();
        ui.on_delete_selected(move || {
            if !busy.replace(true) {
                let _ = tx.send(Command::Delete(selected.borrow().iter().cloned().collect()));
            }
        });
    }
    {
        let tx = tx.clone();
        let busy = busy.clone();
        ui.on_undo_delete(move || {
            if !busy.replace(true) {
                let _ = tx.send(Command::UndoDelete);
            }
        });
    }
    {
        let tx = tx.clone();
        let busy = busy.clone();
        ui.on_empty_trash(move || {
            if !busy.replace(true) {
                let _ = tx.send(Command::EmptyTrash);
            }
        });
    }
    {
        let weak = ui.as_weak();
        let metadata = metadata.clone();
        let details_path = details_path.clone();
        let entries = entries.clone();
        let visible = visible.clone();
        ui.on_show_details(move|index|{
            if let (Some(ui),Some(&i))=(weak.upgrade(),visible.borrow().get(index as usize)){
                let entries=entries.borrow();let e=&entries[i];*details_path.borrow_mut()=Some(e.mod_path.clone());
                let meta=metadata.borrow();let config=&meta[e.mod_path.to_string_lossy().as_ref()]["config"];
                ui.set_game_config_enabled(config["enabled"].as_bool().unwrap_or(false));
                ui.set_game_device(config["device"].as_i64().unwrap_or(ui.get_device() as i64).clamp(0,4) as i32);
                let screen=read_resolution(config,screen_settings(&ui));
                ui.set_game_resolution(screen.mode);ui.set_game_custom_width(screen.width);ui.set_game_custom_height(screen.height);
                ui.set_game_font(config["font"].as_i64().unwrap_or(ui.get_font_region() as i64).clamp(0,4) as i32);
                ui.set_game_execution(if execution::AVAILABLE {execution::override_index(config["execution"].as_i64())} else {0});
                ui.set_game_config_note("".into());
                let size=std::fs::metadata(&e.mod_path).map(|m|m.len()).unwrap_or(0);
                ui.set_details(i18n::render("{0}\n\n版本：{1}\n发行方：{2}\n适配：{3}\n声明分辨率：{4}\n模块大小：{5} KiB\n\n独立配置作用于此应用，下次启动生效。",&[e.app_name.as_deref().unwrap_or(&e.title).into(),e.version.clone().unwrap_or_else(||i18n::text("未声明")),e.vendor.clone().unwrap_or_else(||i18n::text("未声明")),e.build.to_string(),e.screen.map(|(w,h)|format!("{w}×{h}")).unwrap_or_else(||i18n::text("跟随机型")),(size/1024).to_string()]).into());
            }
        });
    }
    {
        let weak = ui.as_weak();
        ui.on_map_key(move |slot,target| {
            if let Some(ui)=weak.upgrade() {
                let mut map:Vec<_>=ui.get_key_map().iter().collect();
                if let Some(value)=map.get_mut(slot as usize) {
                    if target == -1 {*value=key_mapping::identity(slot as usize);}
                    else if (0..key_mapping::TARGETS.len() as i32).contains(&target) {*value=target;}
                    else {return;}
                    show_key_mapping(&ui,map);ui.invoke_save_settings();
                }
            }
        });
        let weak=ui.as_weak();
        ui.on_reset_key_map(move||{if let Some(ui)=weak.upgrade(){show_key_mapping(&ui,key_mapping::load(|_|None));ui.invoke_save_settings();}});

    }
    {
        let weak = ui.as_weak();
        let shared = shared.clone();
        let held = held.clone();
        ui.on_rotate_game(move || {
            if let Some(ui) = weak.upgrade() {
                release(&shared, &held);
                ui.set_rotation((ui.get_rotation() + 1) % 4);
                ui.invoke_save_settings();
            }
        });
    }
    {
        let weak = ui.as_weak();
        ui.on_reset_settings(move || {
            if let Some(ui) = weak.upgrade() {
                apply_settings(&ui, &serde_json::json!({}));
                ui.invoke_save_settings();
                ui.set_status(i18n::text("基本设置已重置，游戏和收藏已保留").into());
            }
        });
    }
    {
        let weak = ui.as_weak();
        let logs = logs.clone();
        ui.on_clear_logs(move || {
            logs.clear();
            if let Some(ui) = weak.upgrade() {
                ui.set_log_text("".into());
                ui.set_log_count(0);
            }
        });
    }
    {
        let weak = ui.as_weak();
        ui.on_host_key(move |key, down| {
            if let Some(ui) = weak.upgrade() {
                let names = [
                    slint::platform::Key::UpArrow,
                    slint::platform::Key::DownArrow,
                    slint::platform::Key::LeftArrow,
                    slint::platform::Key::RightArrow,
                    slint::platform::Key::Return,
                    slint::platform::Key::Escape,
                ];
                let code = names
                    .iter()
                    .position(|k| {
                        let text: slint::SharedString = (*k).into();
                        text == key
                    })
                    .map(|i| input::KEYS[i])
                    .or_else(|| match key.as_str() {
                        " " => Some(0xe035),
                        "*" => Some(0xe02b),
                        "#" => Some(0xe02c),
                        s if s.len() == 1 && s.as_bytes()[0].is_ascii_digit() => {
                            Some(0xe021 + (s.as_bytes()[0] - b'0') as u32)
                        }
                        _ => None,
                    });
                if let Some(code) = code {
                    let owner=65536+key.chars().next().unwrap_or_default() as i32;
                    ui.invoke_key_edge(code as i32, down, owner);
                }
            }
        });
    }
    {
        let shared = shared.clone();
        let held = held.clone();
        let frame = last_frame.clone();
        let weak = ui.as_weak();
        ui.on_pointer(move |event, x, y, area_w, area_h| {
            if let (Some(ui), Some(run), Some(frame)) = (
                weak.upgrade(),
                shared.borrow().as_ref(),
                frame.borrow().as_ref(),
            ) {
                if run.paused() || ui.get_session_menu() {
                    return;
                }
                if let Some((x, y)) = input::point_scaled(
                    x,
                    y,
                    area_w,
                    area_h,
                    frame.width,
                    frame.height,
                    ui.get_rotation(),
                    ui.get_integer_scale(),
                    ui.window().scale_factor(),
                ) {
                    let mut held = held.borrow_mut();
                    let code = match event {
                        0 => {
                            if held.pointer.is_some() {
                                return;
                            }
                            held.pointer = Some((x, y));
                            quoin::abi::generated::EVT_POINTER_DOWN
                        }
                        1 => {
                            if held.pointer.is_none() {
                                return;
                            }
                            held.pointer = Some((x, y));
                            quoin::abi::generated::EVT_POINTER_MOVE
                        }
                        _ => {
                            if held.pointer.take().is_none() {
                                return;
                            }
                            quoin::abi::generated::EVT_POINTER_UP
                        }
                    };
                    run.contact(code, x, y);
                }
            }
        });
    }
    {
        let tx = tx.clone();
        let frame = last_frame.clone();
        let weak = ui.as_weak();
        ui.on_screenshot(move || {
            if let Some(frame) = frame.borrow().as_ref() {
                let _ = tx.send(Command::Screenshot(
                    frame.pixels.clone(),
                    frame.width,
                    frame.height,
                ));
            } else if let Some(ui) = weak.upgrade() {
                ui.set_status(i18n::text("尚无可保存的游戏画面").into());
            }
        });
    }
    {
        let weak = ui.as_weak();
        let path = details_path.clone();
        let metadata = metadata.clone();
        let file = metadata_path.clone();
        let dirty = model_dirty.clone();
        ui.on_save_game_config(move||{if let (Some(ui),Some(path))=(weak.upgrade(),path.borrow().as_ref()){
        metadata.borrow_mut()[path.to_string_lossy().as_ref()]["config"]=serde_json::json!({"enabled":ui.get_game_config_enabled(),"device":ui.get_game_device(),"resolution":ui.get_game_resolution(),"customWidth":ui.get_game_custom_width(),"customHeight":ui.get_game_custom_height(),"font":ui.get_game_font(),"execution":execution::override_value(ui.get_game_execution())});
        if library_state::save(&file,&metadata.borrow()).is_ok(){ui.set_game_config_note(i18n::text("已保存，下次启动生效").into());ui.set_status(i18n::text("应用独立配置已保存，下次启动生效").into());}else{ui.set_game_config_note(i18n::text("保存失败，仅本次生效").into());ui.set_status(i18n::text("独立配置保存失败，仅本次生效").into());}dirty.set(true);
    }});
    }
    {
        let weak=ui.as_weak();let shared=shared.clone();let held=held.clone();
        let layout_file=settings_path.clone();
        let draft=Rc::new(RefCell::new(None::<pad_layout::Layouts>));
        let editor_regions=Rc::new(RefCell::new(std::collections::BTreeMap::<u32,(f32,f32,f32,f32)>::new()));
        let regions=editor_regions.clone();
        ui.global::<PadEditorRegistry>().on_region(move|code,x,y,w,h|{regions.borrow_mut().insert(code as u32,(x,y,w,h));});
        let edit_ui=weak.clone();let changes=draft.clone();
        let dragging=Rc::new(RefCell::new(None::<(usize,pad_layout::Drag)>));
        let pointer_drag=dragging.clone();
        ui.on_pad_edit_pointer(move|action,x,y|{
            let Some(ui)=edit_ui.upgrade() else{return};
            if !ui.get_pad_editing() || action==3 {pointer_drag.borrow_mut().take();return;}
            if action==0 {
                pointer_drag.borrow_mut().take();
                let regions=editor_regions.borrow();
                let Some((_,_,w,h))=regions.get(&0).copied() else{return};
                let hit=pad_layout::CODES.iter().enumerate().rev().find(|(_,c)|regions.get(*c).is_some_and(|(rx,ry,rw,rh)|x>=*rx&&y>=*ry&&x<rx+rw&&y<ry+rh));
                if let Some((i,_))=hit {
                    if let Some(layouts)=changes.borrow().as_ref(){
                        let key=&layouts.screens[ui.get_pad_orientation() as usize][i];
                        *pointer_drag.borrow_mut()=Some((i,pad_layout::Drag::new(x,y,key.x,key.y,w,h)));
                    }
                    ui.invoke_pad_action(5,i as i32);
                }
            } else {
                let drag=pointer_drag.borrow().clone();
                if let Some((i,drag))=drag {
                    let (cx,cy)=drag.position(x,y);ui.invoke_pad_reposition(i as i32,cx,cy,action==2&&ui.get_pad_snap());
                }
                if action==2 {pointer_drag.borrow_mut().take();}
            }
        });
        let changes=draft.clone();let edit_ui=weak.clone();
        ui.on_pad_reposition(move|index,x,y,snap| {
            if let (Some(ui),Some(layouts))=(edit_ui.upgrade(),changes.borrow_mut().as_mut()) {
                let screen=ui.get_pad_orientation().clamp(0,1) as usize;
                if let Some(key)=layouts.screens[screen].get_mut(index as usize) {
                    pad_layout::move_key(key,x,y,snap);update_pad_button(&ui,index as usize,key);
                }
            }
        });
        let changes=draft.clone();let edit_ui=weak.clone();
        ui.on_pad_adjust(move|scale,alpha,shown| {
            if let (Some(ui),Some(layouts))=(edit_ui.upgrade(),changes.borrow_mut().as_mut()) {
                let i=ui.get_pad_selected().clamp(0,19) as usize;
                let key=&mut layouts.screens[ui.get_pad_orientation().clamp(0,1) as usize][i];
                key.scale=scale.clamp(60.,180.)/100.;key.opacity=alpha.clamp(15.,100.)/100.;key.visible=shown;
                update_pad_button(&ui,i,key);
            }
        });
        ui.on_pad_action(move|action,value| {
            let Some(ui)=weak.upgrade() else{return};
            if matches!(action,0|1|2|3|4|6|7){dragging.borrow_mut().take();}
            match action {
                0 => {
                    release(&shared,&held);
                    if let Some(run)=shared.borrow().as_ref(){run.set_paused(true);ui.set_paused(true);}
                    let layouts=pad_layout::Layouts::load(&controller_settings(&ui)).editor_draft(ui.get_pad_layout(),ui.get_pad_scale(),ui.get_pad_opacity());
                    ui.set_pad_error("".into());ui.set_pad_panel(0);
                    ui.set_pad_orientation(i32::from(ui.get_landscape()));ui.set_pad_selected(0);
                    show_pad_layout(&ui,&layouts,ui.get_pad_orientation() as usize);selected_pad_key(&ui,&layouts);
                    *draft.borrow_mut()=Some(layouts);ui.set_confirm_action("".into());ui.set_pad_editing(true);
                }
                1|2 => {
                    if action==1 {
                        if let Some(mut layouts)=draft.borrow().clone(){
                            let previous=(ui.get_pad_config(),ui.get_custom_pad(),ui.get_pad_visible());
                            layouts.enabled=true;ui.set_custom_pad(true);ui.set_pad_visible(true);
                            ui.set_pad_config(layouts.save().to_string().into());
                            if library_state::save(&layout_file,&settings(&ui)).is_err(){
                                ui.set_pad_config(previous.0);ui.set_custom_pad(previous.1);ui.set_pad_visible(previous.2);
                                ui.set_pad_error(i18n::text("布局保存失败，请检查可用空间后重试").into());return;
                            }
                            ui.set_status(if ui.get_playing(){"布局已保存，点击继续运行"}else{"布局已保存"}.into());
                        }
                    }
                    draft.borrow_mut().take();
                    ui.set_pad_panel(0);ui.set_pad_editing(false);
                    show_live_pad_layout(&ui);
                }
                3 => if let Some(layouts)=draft.borrow_mut().as_mut(){
                    let screen=ui.get_pad_orientation().clamp(0,1) as usize;
                    layouts.screens[screen]=pad_layout::preset(value.clamp(0,2),screen);
                    show_pad_layout(&ui,layouts,screen);selected_pad_key(&ui,layouts);
                },
                4 => if let Some(layouts)=draft.borrow().as_ref(){
                    ui.set_pad_orientation(value.clamp(0,1));show_pad_layout(&ui,layouts,value.clamp(0,1) as usize);selected_pad_key(&ui,layouts);
                },
                5 => if let Some(layouts)=draft.borrow().as_ref(){
                    ui.set_pad_selected(value.clamp(0,19));selected_pad_key(&ui,layouts);
                },
                6 => if let Some(layouts)=draft.borrow_mut().as_mut(){
                    let i=ui.get_pad_selected().clamp(0,19) as usize;
                    let key=&mut layouts.screens[ui.get_pad_orientation().clamp(0,1) as usize][i];
                    pad_layout::nudge_key(key,value,ui.get_pad_snap());update_pad_button(&ui,i,key);
                },
                7 => if let Some(layouts)=draft.borrow().as_ref(){
                    ui.set_pad_selected((ui.get_pad_selected()+value.clamp(-1,1)).rem_euclid(20));selected_pad_key(&ui,layouts);
                },
                _ => {}
            }
        });
    }
    #[cfg(target_os="android")]{
        let weak=ui.as_weak();let touches=RefCell::new(pad_touch::PadTouches::default());
        let regions=Rc::new(RefCell::new(std::collections::BTreeMap::<u32,(pad_touch::Rect,i32)>::new()));
        let updates=regions.clone();
        ui.global::<PadRegistry>().on_region(move|code,x,y,w,h,epoch|{updates.borrow_mut().insert(code as u32,(pad_touch::Rect{x,y,w,h},epoch));});
        i_slint_backend_android_activity::set_touch_filter(move|action,index,points|{
            let Some(ui)=weak.upgrade()else{return false};
            if ui.get_session_menu() {
                touches.borrow_mut().handle(None,3,0,&[]);
                return false;
            }
            // The menu sits above editable overlay keys. Its actual rendered rectangle wins,
            // including when a second finger opens it while a game button is still held.
            if (action==0 || action==5) && ui.get_playing() && !ui.get_pad_editing()
                && !ui.get_key_mapping_open() && !ui.get_run_settings() && !ui.get_run_diagnostics() && ui.get_confirm_action().is_empty() {
                let menu_hit=points.get(index).is_some_and(|(_,x,y)|regions.borrow().get(&u32::MAX)
                    .is_some_and(|(r,_)|*x>=r.x&&*y>=r.y&&*x<r.x+r.w&&*y<r.y+r.h));
                if menu_hit {
                    touches.borrow_mut().handle(None,3,0,&[]);
                    ui.invoke_session_action(0);
                    return true;
                }
            }
            let pad=if ui.get_playing() && !ui.get_pad_editing() && !ui.get_paused() && ui.get_pad_visible()
                && !ui.get_key_mapping_open() && !ui.get_run_settings() && !ui.get_run_diagnostics() && ui.get_confirm_action().is_empty() {
                let shown:BTreeSet<u32>=ui.get_pad_buttons().iter().filter(|b|b.shown).map(|b|b.code as u32).collect();
                let regions=regions.borrow();
                let epoch=regions.values().map(|(_,e)|*e).max().unwrap_or(0);
                pad_touch::Pad::new(pad_layout::CODES.iter().rev()
                    .filter(|c|shown.contains(*c))
                    .filter_map(|c|regions.get(c).filter(|(_,e)|*e==epoch).map(|(r,_)|(*c,*r))).collect())
            }else{None};
            let edges=touches.borrow_mut().handle(pad,action,index,&points);
            if let Some(edges)=edges{for(code,down,owner)in edges{ui.invoke_key_edge(code as i32,down,owner);}true}else{false}
        });
    }
    let inbox = root.join("inbox");
    let resource_inbox=root.join("resource-inbox");
    let resource_scan_at=std::cell::Cell::new(Instant::now());
    let weak = ui.as_weak();
    let timer = slint::Timer::default();
    let tx_poll = tx.clone();
    let logs_shutdown=logs.clone();
    let logs_at=std::cell::Cell::new(Instant::now());
    let log_revision=std::cell::Cell::new(u64::MAX);
    let log_stats_at=std::cell::Cell::new(Instant::now());
    let log_underruns=std::cell::Cell::new(0u64);
    let log_pause=std::cell::Cell::new(false);
    let ending = std::cell::Cell::new(false);

    let previous_query = RefCell::new(String::new());
    let pad_state = RefCell::new(None);
    timer.start(
        slint::TimerMode::Repeated,
        Duration::from_millis(16),
        move || {
            let Some(ui) = weak.upgrade() else {
                return;
            };
            #[cfg(target_os = "android")]
            if ANDROID_STOP.swap(false, std::sync::atomic::Ordering::Relaxed) {
                release(&shared, &held);
                let _ = tx_poll.send(Command::Stop);
            }
            if !busy.get() && !ui.get_playing() {
                if let Ok(files) = std::fs::read_dir(&inbox) {
                    if let Some(file) = files.flatten().find(|e| {
                        e.path()
                            .extension()
                            .is_some_and(|s| s == "zip" || s == "restore" || s == "folder")
                    }) {
                        busy.set(true);
                        let command = if file.path().extension().is_some_and(|s| s == "restore") {
                            Command::Restore(file.path())
                        } else {
                            Command::Import(file.path().to_string_lossy().into_owned())
                        };
                        let _ = tx_poll.send(command);
                    }
                }
            }
            if !busy.get() && resource_scan_at.get().elapsed()>=Duration::from_millis(500) {
                resource_scan_at.set(Instant::now());
                if let Ok(files)=std::fs::read_dir(&resource_inbox) {
                    if let Some(file)=files.flatten().find(|f|f.path().extension().and_then(|s|s.to_str()).is_some_and(|s|resources::Kind::Font.accepts(s)||resources::Kind::Bank.accepts(s))) {
                        let path=file.path();let kind=if path.extension().is_some_and(|e|e=="sf2"){resources::Kind::Bank}else{resources::Kind::Font};
                        let name=std::fs::read_to_string(path.with_extension("name")).unwrap_or_else(|_|"导入资源".into());
                        busy.set(true);let _=tx_poll.send(Command::ImportResource(path,kind,name));
                    }
                }
            }
            #[cfg(target_os="android")]
            if ANDROID_BACK.swap(false,Ordering::Relaxed){
                ui.invoke_navigate_back();
            }
            let mut logs_changed=false;
            while let Ok(reply) = reply_rx.try_recv() {logs_changed=true;
                match reply {
                    Reply::Resources(list,message)=>{*resource_catalog.borrow_mut()=list;show_resources(&ui,&resource_catalog.borrow());busy.set(false);ui.invoke_save_settings();ui.set_status(i18n::text(&message).into());logs.record("info","resource",message);}
                    Reply::ExportReady=>{busy.set(false);ui.set_status(i18n::text("所选应用包已准备好，包含资源与存档").into());#[cfg(target_os="android")]android_host::export_games();}
                    Reply::ScreenshotReady=>{ui.set_status(i18n::text("截图已准备好").into());#[cfg(target_os="android")] android_host::screenshot();}
                    Reply::BackupReady => {
                        busy.set(false);
                        ui.set_status(i18n::text("游戏库备份已准备好").into());
                        #[cfg(target_os = "android")]
                        android_host::backup();
                    }
                    Reply::Library(list) => {
                        ui.set_application_count(list.len() as i32);
                        *entries.borrow_mut() = list;
                        selected.borrow_mut().clear();
                        model_dirty.set(true);
                        visible.borrow_mut().clear();
                        busy.set(false);
                    }
                    Reply::Started(run,output_available,engine,requested) => {ui.set_session_menu(false);ui.set_run_settings(false);ui.set_run_diagnostics(false);audio_online.set(output_available);stats_at.set(Instant::now());stats_presentations.set(0);
                        log_underruns.set(0);log_stats_at.set(Instant::now());log_pause.set(run.paused());
                        ui.set_session_execution(requested);
                        ui.set_cpu_engine(i18n::text(&engine).into());
                        ui.set_has_session(true);ui.set_diagnostic_metrics(empty_diagnostic_rows());
                        ending.set(false);
                        #[cfg(target_os = "android")]
                        if ANDROID_BACKGROUND.load(std::sync::atomic::Ordering::Relaxed) {
                            run.set_paused(true);
                        }
                        #[cfg(target_os = "android")]
                        {
                            *ANDROID_SESSION.lock().unwrap() = Some(Arc::downgrade(&run));
                        }
                        let paused=run.paused();
                        *shared.borrow_mut() = Some(run);
                        busy.set(false);
                        ui.set_preferences(false);
                        ui.set_playing(true);
                        ui.set_paused(paused);
                        ui.set_status(i18n::text("会话运行中 · 存档写入应用私有库").into());
                        if let Some(path)=pending.borrow_mut().take(){metadata.borrow_mut()[path.to_string_lossy().as_ref()]["lastPlayed"]=serde_json::json!(SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs());let _=library_state::save(&metadata_path,&metadata.borrow());model_dirty.set(true);}
                        logs.record("info","session",format!("started requested={requested} engine={} audioConnected={output_available}",ui.get_cpu_engine()));
                    }
                    Reply::Status(text, safe) => {
                        logs.record("info","frontend",&text);
                        let text=if ui.get_privacy(){safe}else{text};
                        ui.set_status(i18n::text(&text).into());
                        busy.set(false);
                    }
                    Reply::Failure(stage,error) => {
                        logs.record("error",stage,&error);logs.persist();
                        let message=if ui.get_privacy(){diagnostics::redact(&error)}else{error.chars().take(4096).collect()};
                        ui.set_status(format!("{stage}: {}",i18n::text(&message)).into());busy.set(false);
                    }
                    Reply::Ended => {
                        ui.set_has_session(false);
                        ui.set_session_menu(false);ui.set_game_icon(slint::Image::default());
                        #[cfg(debug_assertions)]
                        if let Some(run)=shared.borrow().as_ref() {
                            let mut snapshot=session_metrics(run,last_frame.borrow().as_ref().map(|f|f.presentations).unwrap_or(0),ui.get_session_execution());
                            snapshot["active"]=false.into();
                            let _=library_state::save(&root.join("quoin-runtime.json"),&snapshot);
                        }
                        shared.borrow_mut().take();
                        held.borrow_mut().clear();held.borrow_mut().pointer.take();
                        busy.set(false);
                        if ui.get_playing(){
                            let previous=ui.get_runtime_info().to_string();
                            ui.set_runtime_info(if previous.starts_with(&i18n::text("会话已结束")){previous.into()}else{format!("{}\n{previous}",i18n::text("会话已结束")).into()});
                            if ui.get_status()==i18n::text("正在退出会话…").as_str() || ui.get_status().starts_with(&i18n::text("会话运行中")){ui.set_status(i18n::text("会话已结束").into());}
                        }ui.set_run_settings(false);ui.set_run_diagnostics(false);
                        ui.set_playing(false);last_frame.borrow_mut().take();pending.borrow_mut().take();
                        logs.record("info","frontend","session closed; frame and held inputs cleared");logs.persist();
                        ui.set_frame(slint::Image::default());
                    }
                }
            }
            if !ui.get_pad_editing() {
                let state=(ui.get_landscape(),ui.get_custom_pad(),ui.get_pad_mode(),ui.get_pad_layout(),ui.get_pad_scale(),ui.get_pad_opacity(),ui.get_pad_visible(),ui.get_pad_config());
                if pad_state.borrow().as_ref()!=Some(&state) {
                    release(&shared,&held);
                    show_live_pad_layout(&ui);
                    logs.record("info","input",format!("controller layout: mode={} source={} orientation={} preset={} scale={} opacity={}",if state.2==1 {"overlay"} else {"separate"},if state.1 {"custom"} else {"preset"},if state.0 {"landscape"} else {"portrait"},state.3,state.4,state.5));
                    *pad_state.borrow_mut()=Some(state);
                }
            }
            ui.global::<PadRegistry>().set_tick(ui.global::<PadRegistry>().get_tick().wrapping_add(1));ui.set_working(busy.get());ui.set_pixel_ratio(ui.window().scale_factor());
            ui.set_selected_count(selected.borrow().len() as i32);
            ui.set_monitor(held.borrow().labels().into());
            let (presses,releases,owners)=held.borrow().counts();ui.set_input_summary(format!("{presses} / {releases} / {owners}").into());
            let states:Vec<bool>=(0xe021..=0xe037).map(|c|held.borrow().logical_down(c)).collect();
            if ui.get_key_states().iter().collect::<Vec<_>>()!=states{ui.set_key_states(ModelRc::new(VecModel::from(states)));}
            if logs_changed || logs_at.get().elapsed()>=Duration::from_millis(500) {
                if log_revision.replace(logs.revision())!=logs.revision(){ui.set_log_count(logs.len() as i32);ui.set_log_text(logs.text().into());}
                logs_at.set(Instant::now());
            }
            let query=ui.get_query().to_lowercase();
            let query_key=format!("{}|{}|{}",query,ui.get_sort_order(),ui.get_favorites_only());
            if model_dirty.replace(false) || *previous_query.borrow() != query_key {
                *previous_query.borrow_mut() = query_key;
                let list = entries.borrow();
                let mut indices: Vec<_> = list
                    .iter()
                    .enumerate()
                    .filter(|(_, e)| {
                        (!ui.get_favorites_only() || metadata.borrow()[e.mod_path.to_string_lossy().as_ref()]["favorite"].as_bool().unwrap_or(false)) && format!("{} {}", e.title, e.app_name.as_deref().unwrap_or(""))
                            .to_lowercase()
                            .contains(&query)
                    })
                    .map(|(i, _)| i)
                    .collect();
                indices.sort_by(|&a,&b|{
                    let meta=metadata.borrow();let ma=&meta[list[a].mod_path.to_string_lossy().as_ref()];let mb=&meta[list[b].mod_path.to_string_lossy().as_ref()];
                    match ui.get_sort_order(){1=>mb["lastPlayed"].as_u64().unwrap_or(0).cmp(&ma["lastPlayed"].as_u64().unwrap_or(0)),2=>mb["favorite"].as_bool().unwrap_or(false).cmp(&ma["favorite"].as_bool().unwrap_or(false)),_=>std::cmp::Ordering::Equal}.then_with(||list[a].title.to_lowercase().cmp(&list[b].title.to_lowercase()))
                });
                let rows = indices
                    .iter()
                    .map(|&i| {
                        let icon = list[i]
                            .icon
                            .as_ref()
                            .filter(|icon| {
                                icon.width <= 512
                                    && icon.height <= 512
                                    && icon.rgb.len() == icon.width * icon.height * 3
                            })
                            .map(|icon| {
                                slint::Image::from_rgb8(
                                    slint::SharedPixelBuffer::<slint::Rgb8Pixel>::clone_from_slice(
                                        &icon.rgb,
                                        icon.width as u32,
                                        icon.height as u32,
                                    ),
                                )
                            })
                            .unwrap_or_default();
                        Game {
                            title: list[i]
                                .app_name
                                .clone()
                                .unwrap_or_else(|| list[i].title.clone())
                                .into(),
                            detail: format!(
                                "{}  {}",
                                list[i].version.as_deref().unwrap_or("BREW"),
                                list[i].build
                            )
                            .into(),
                            icon,
                            favorite:metadata.borrow()[list[i].mod_path.to_string_lossy().as_ref()]["favorite"].as_bool().unwrap_or(false),
                            selected:selected.borrow().contains(&list[i].mod_path),
                        }
                    })
                    .collect::<Vec<_>>();
                ui.set_games(ModelRc::new(VecModel::from(rows)));
                *visible.borrow_mut() = indices;
            }
            if let Some(run) = shared.borrow().as_ref() {
                if !run.paused(){for code in held.borrow_mut().repeats(Instant::now()){run.repeat_with(code,0);}}
                if run.paused() && !ui.get_paused() {
                    ui.set_paused(true);
                    for code in held.borrow_mut().clear() {
                        run.release(code);
                    }
                }
                if let Some(frame) = run.take_frame() {
                    ui.set_frame_width(frame.width as i32);ui.set_frame_height(frame.height as i32);
                    ui.set_frame(frame_image(&frame,ui.get_display_filter()));*last_frame.borrow_mut()=Some(frame);
                }
                let status = run.status();
                if log_pause.replace(run.paused())!=run.paused(){logs.record("info","lifecycle",if run.paused(){"paused"}else{"resumed"});}
                if stats_at.get().elapsed()>=Duration::from_millis(500){
                    ui.set_cpu_engine(i18n::text(&execution::label(status.native_jit,status.jit.map(|s|s.blocks))).into());
                    let jit_detail = match status.native_jit {
                        Some(s) => i18n::render("{0} 块 · {1} MiB · {2}",&[status.jit.map(|j|j.blocks).unwrap_or(0).to_string(),(s.capacity/(1024*1024)).to_string(),if s.dual_mapped{"RW/RX".into()}else{i18n::text("单映射")}]),
                        None => i18n::text("逐条执行 ARM / Thumb 指令"),
                    };
                    ui.set_jit_detail(jit_detail.into());
                    let elapsed=stats_at.get().elapsed().as_secs_f32();let presentations=last_frame.borrow().as_ref().map(|f|f.presentations).unwrap_or(0);
                    let fps=presentations.wrapping_sub(stats_presentations.get()) as f32/elapsed;
                    if log_stats_at.get().elapsed()>=Duration::from_secs(2){
                        let underruns=run.audio_underruns();let added=underruns.saturating_sub(log_underruns.replace(underruns));
                        let busy_ms=status.turn_started_at.filter(|_|status.turn_active).map(|t|t.elapsed().as_millis()).unwrap_or(0);
                        logs.record(if added>0{"warn"}else{"info"},"stats",format!("paused={} fps={fps:.1} guestMs={} turns={} steps={} lastTurnUs={} activeTurnMs={busy_ms} jit={:?} underruns={underruns} delta={added}",run.paused(),status.clock_ms,status.turns,run.guest_steps(),status.emulator.as_micros(),status.jit.map(|j|(j.blocks,j.compiled,j.invalidations))));
                        log_stats_at.set(Instant::now());
                    }
                    let dimensions=last_frame.borrow().as_ref().map(|f|format!("{}×{}",f.width,f.height)).unwrap_or_else(||"等待画面".into());
                    let audio_state=if !audio_online.get(){"不可用"}else if audio_level(&ui)==0{"静音"}else{"已连接"};
                    let audio_detail=format!("{} Hz",run.audio_rate());
                    ui.set_diagnostic_metrics(diagnostic_rows([
                        ("帧率",format!("{fps:.1} FPS"),if run.paused(){"暂停中"}else{"画面提交 / 秒"},false),
                        ("画面",dimensions.clone(),"游戏原始分辨率",false),
                        ("虚拟时钟",format!("{:.1} s",status.clock_ms as f64/1000.),"游戏内部时间",false),
                        ("执行轮次",status.turns.to_string(),"已完成的执行轮次",false),
                        ("音频输出",audio_state.into(),&audio_detail,!audio_online.get()),
                        ("音频欠载",run.audio_underruns().to_string(),"会话累计次数",run.audio_underruns()>0),
                    ]));
                    ui.set_runtime_info(i18n::render("{0} · {1} · {2} FPS\n{3} · 虚拟时钟 {4} ms · {5} turns\n音频{6} · {7} Hz · 欠载 {8} 次",&[i18n::text(if run.paused(){"已暂停"}else{"运行中"}),i18n::text(&dimensions),format!("{fps:.1}"),ui.get_cpu_engine().to_string(),status.clock_ms.to_string(),status.turns.to_string(),i18n::text(audio_state),run.audio_rate().to_string(),run.audio_underruns().to_string()]).into());
                    stats_at.set(Instant::now());stats_presentations.set(presentations);
                    // Debug APK only: one bounded, private, address-free snapshot for device tests.
                    #[cfg(debug_assertions)]
                    if metrics_at.get().elapsed() >= Duration::from_secs(2) {
                        let snapshot=session_metrics(run,presentations,ui.get_session_execution());
                        let _=library_state::save(&root.join("quoin-runtime.json"),&snapshot);
                        metrics_at.set(Instant::now());
                    }
                }
                if status.why != quoin::session::End::Running && !ending.replace(true) {
                    if let Some(error)=status.ended.as_ref(){logs.record("error","guest",error);logs.persist();ui.set_status(if ui.get_privacy(){diagnostics::redact(error).into()}else{error.clone().into()});}
                    else {logs.record("info","session",format!("end signalled: {:?}",status.why));ui.set_status(format!("{} · {:?}",i18n::text("会话已结束"),status.why).into());}
                    let _ = tx_poll.send(Command::Stop);
                } else if status.why == quoin::session::End::Running {
                    ending.set(false);
                }

                if !ui.window().is_visible() {
                    run.set_paused(true);
                }
            }
        },
    );
    let _ = tx.send(Command::Scan);
    ui.run()?;
    let _ = tx.send(Command::Quit);
    let _ = join.join();
    logs_shutdown.persist();
    Ok(())
}
fn release(shared: &RefCell<Option<Arc<quoin::session::Shared>>>, held: &RefCell<input::Holds>) {
    if let Some(run) = shared.borrow().as_ref() {
        if let Some((x, y)) = held.borrow_mut().pointer.take() {
            run.contact(quoin::abi::generated::EVT_POINTER_UP, x, y);
        }
        for code in held.borrow_mut().clear() {
            run.release(code);
        }
    }
}
#[cfg(target_os = "android")]
#[no_mangle]
fn android_main(app: slint::android::android_activity::AndroidApp) {
    let root = app.internal_data_path();
    if android_host::init(&app).is_err() {
        return;
    }
    if slint::android::init(app).is_err() {
        android_host::notify("无法初始化移动界面");
        android_host::shutdown();
        return;
    }
    if run(root).is_err() {
        android_host::notify("前端初始化失败，请检查版本与设备支持");
    }
    android_host::shutdown();
}
#[cfg(target_os = "android")]
mod android_host {
    use jni::{objects::GlobalRef, JavaVM};
    use std::sync::Mutex;
    static HOST: Mutex<Option<(JavaVM, GlobalRef)>> = Mutex::new(None);
    pub fn init(
        app: &slint::android::android_activity::AndroidApp,
    ) -> Result<(), Box<dyn std::error::Error>> {
        let vm = unsafe { JavaVM::from_raw(app.vm_as_ptr().cast())? };
        let activity = {
            let env = vm.attach_current_thread()?;
            let object = unsafe { jni::objects::JObject::from_raw(app.activity_as_ptr().cast()) };
            env.new_global_ref(&object)?
        };
        *HOST.lock().map_err(|_| "Android host unavailable")? = Some((vm, activity));
        Ok(())
    }
    pub fn shutdown() { *HOST.lock().unwrap_or_else(|p|p.into_inner())=None; }
    pub fn notify(text: &str) {
        let host=HOST.lock().unwrap_or_else(|p|p.into_inner());
        if let Some((vm, activity)) = host.as_ref() {
            if let Ok(mut env) = vm.attach_current_thread() {
                if let Ok(text) = env.new_string(text) {
                    let object = jni::objects::JObject::from(text);
                    let _ = env.call_method(
                        activity,
                        "showMessage",
                        "(Ljava/lang/String;)V",
                        &[jni::objects::JValue::Object(&object)],
                    );
                }
            }
        }
    }
    pub fn close() {
        call("closeApplication");
    }
    pub fn export_games() {
        call("exportGames");
    }
    pub fn haptic() {
        call("haptic");
    }
    pub fn screenshot() {
        call("exportScreenshot");
    }
    pub fn backup() {
        call("exportLibrary");
    }
    pub fn restore() {
        call("pickBackup");
    }
    fn call(method: &str) {
        let host=HOST.lock().unwrap_or_else(|p|p.into_inner());
        if let Some((vm, activity)) = host.as_ref() {
            if let Ok(mut env) = vm.attach_current_thread() {
                let _ = env.call_method(activity, method, "()V", &[]);
            }
        }
    }
    pub fn export() {
        let host=HOST.lock().unwrap_or_else(|p|p.into_inner());
        if let Some((vm, activity)) = host.as_ref() {
            if let Ok(mut env) = vm.attach_current_thread() {
                let _ = env.call_method(activity, "exportDiagnostics", "()V", &[]);
            }
        }
    }
    pub fn pick() {
        let host=HOST.lock().unwrap_or_else(|p|p.into_inner());
        if let Some((vm, activity)) = host.as_ref() {
            if let Ok(mut env) = vm.attach_current_thread() {
                let _ = env.call_method(activity, "pickGames", "()V", &[]);
            }
        }
    }
    pub fn pick_resource(kind:i32) {
        let host=HOST.lock().unwrap_or_else(|p|p.into_inner());
        if let Some((vm,activity))=host.as_ref(){if let Ok(mut env)=vm.attach_current_thread(){let _=env.call_method(activity,"pickResource","(I)V",&[jni::objects::JValue::Int(kind)]);}}
    }
    pub fn system_locale()->String {
        let host=HOST.lock().unwrap_or_else(|p|p.into_inner());
        if let Some((vm,activity))=host.as_ref(){if let Ok(mut env)=vm.attach_current_thread(){
            if let Ok(value)=env.call_method(activity,"getSystemLanguage","()Ljava/lang/String;",&[]).and_then(|v|v.l()){
                let value=jni::objects::JString::from(value);
                if let Ok(text)=env.get_string(&value){return text.into();};
            }
        }}"en".into()
    }
    pub fn set_language(locale:&str) {
        let host=HOST.lock().unwrap_or_else(|p|p.into_inner());
        if let Some((vm,activity))=host.as_ref(){if let Ok(mut env)=vm.attach_current_thread(){if let Ok(text)=env.new_string(locale){let value=jni::objects::JObject::from(text);let _=env.call_method(activity,"setInterfaceLanguage","(Ljava/lang/String;)V",&[jni::objects::JValue::Object(&value)]);}}}
    }
}

#[cfg(target_os = "android")]
static ANDROID_SESSION: std::sync::Mutex<Option<std::sync::Weak<quoin::session::Shared>>> =
    std::sync::Mutex::new(None);
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_org_quoin_mobile_QuoinActivity_suspendSession(
    _: *mut std::ffi::c_void,
    _: *mut std::ffi::c_void,
) {
    ANDROID_BACKGROUND.store(true, std::sync::atomic::Ordering::Relaxed);
    if let Ok(slot) = ANDROID_SESSION.lock() {
        if let Some(run) = slot.as_ref().and_then(|s| s.upgrade()) {
            for target in key_mapping::TARGETS.iter().filter(|target|target.code!=0) {
                run.release(target.code);
            }
            run.set_paused(true);
        }
    }
}

#[cfg(target_os = "android")]
static ANDROID_BACKGROUND: std::sync::atomic::AtomicBool =
    std::sync::atomic::AtomicBool::new(false);
#[cfg(target_os = "android")]
static ANDROID_STOP: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_org_quoin_mobile_QuoinActivity_resumeHost(
    _: *mut std::ffi::c_void,
    _: *mut std::ffi::c_void,
) {
    ANDROID_BACKGROUND.store(false, std::sync::atomic::Ordering::Relaxed);
}
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_org_quoin_mobile_QuoinActivity_hasSession(
    _: *mut std::ffi::c_void,
    _: *mut std::ffi::c_void,
) -> u8 {
    u8::from(
        ANDROID_SESSION
            .lock()
            .ok()
            .and_then(|s| s.as_ref().and_then(|r| r.upgrade()))
            .is_some_and(|r| r.status().why == quoin::session::End::Running),
    )
}
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_org_quoin_mobile_QuoinActivity_stopSession(
    _: *mut std::ffi::c_void,
    _: *mut std::ffi::c_void,
) {
    ANDROID_STOP.store(true, std::sync::atomic::Ordering::Relaxed);
}

#[cfg(target_os = "android")]
static ANDROID_BACK: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_org_quoin_mobile_QuoinActivity_requestNavigationBack(
    _: *mut std::ffi::c_void,
    _: *mut std::ffi::c_void,
) {
    ANDROID_BACK.store(true, Ordering::Relaxed);
}
