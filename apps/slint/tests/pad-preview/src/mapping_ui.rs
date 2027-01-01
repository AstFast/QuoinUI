use crate::{
    key_mapping,
    tests::{KeyMappingTestWindow, MappingKey, MappingTarget, RowScroll},
};
use slint::platform::{
    software_renderer::{MinimalSoftwareWindow, RepaintBufferType},
    PointerEventButton, WindowEvent,
};
use slint::{ComponentHandle, Model, ModelRc, VecModel};
use std::{cell::RefCell, io::Write, rc::Rc};

struct Platform(Rc<MinimalSoftwareWindow>);
impl slint::platform::Platform for Platform {
    fn create_window_adapter(
        &self,
    ) -> Result<Rc<dyn slint::platform::WindowAdapter>, slint::PlatformError> {
        Ok(self.0.clone())
    }
}
fn render(window: &MinimalSoftwareWindow, name: &str) {
    for _ in 0..3 {
        slint::platform::update_timers_and_animations();
        window.request_redraw();
        let size = window.size();
        let mut pixels = slint::SharedPixelBuffer::<slint::Rgb8Pixel>::new(size.width, size.height);
        window.draw_if_needed(|renderer| {
            renderer.render(pixels.make_mut_slice(), size.width as usize);
        });
        if let Some(dir) = std::env::var_os("QUOIN_MAPPING_SCREENSHOTS") {
            std::fs::create_dir_all(&dir).unwrap();
            let file = std::path::PathBuf::from(dir).join(format!("{name}.ppm"));
            let mut f = std::io::BufWriter::new(std::fs::File::create(file).unwrap());
            write!(f, "P6\n{} {}\n255\n", size.width, size.height).unwrap();
            for p in pixels.as_slice() {
                f.write_all(&[p.r, p.g, p.b]).unwrap();
            }
        }
    }
}
fn click(window: &MinimalSoftwareWindow, x: f32, y: f32) {
    let position = slint::LogicalPosition::new(x, y);
    window.dispatch_event(WindowEvent::PointerPressed {
        position,
        button: PointerEventButton::Left,
    });
    window.dispatch_event(WindowEvent::PointerReleased {
        position,
        button: PointerEventButton::Left,
    });
    slint::platform::update_timers_and_animations();
}
fn update(model: &VecModel<MappingKey>, slot: i32, target: i32) {
    let t = &key_mapping::TARGETS[target as usize];
    let mut key = model.row_data(slot as usize).unwrap();
    key.target = target;
    key.target_label = t.label.into();
    key.target_glyph = t.glyph.into();
    key.group = t.group;
    key.changed = target != key_mapping::identity(slot as usize);
    model.set_row_data(slot as usize, key);
}
#[test]
fn mapping_sheet_renders_and_a_numeric_target_is_selected_by_touch() {
    let window = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(Platform(window.clone()))).unwrap();
    let ui = KeyMappingTestWindow::new().unwrap();
    let keys = Rc::new(VecModel::from(
        key_mapping::SOURCES
            .iter()
            .enumerate()
            .map(|(i, code)| {
                let t = key_mapping::target(*code).unwrap();
                MappingKey {
                    slot: i as i32,
                    label: t.label.into(),
                    glyph: t.glyph.into(),
                    target: key_mapping::identity(i),
                    target_label: t.label.into(),
                    target_glyph: t.glyph.into(),
                    group: t.group,
                    changed: false,
                }
            })
            .collect::<Vec<_>>(),
    ));
    ui.set_keys(ModelRc::from(keys.clone()));
    ui.set_targets(ModelRc::new(VecModel::from(
        key_mapping::DISPLAY_ORDER
            .iter()
            .map(|i| {
                let t = &key_mapping::TARGETS[*i];
                MappingTarget {
                    value: *i as i32,
                    group: t.group,
                    label: t.label.into(),
                    glyph: t.glyph.into(),
                }
            })
            .collect::<Vec<_>>(),
    )));
    let received = Rc::new(RefCell::new(Vec::new()));
    let changes = received.clone();
    let model = keys.clone();
    let weak = ui.as_weak();
    ui.on_assign(move |slot, target| {
        changes.borrow_mut().push((slot, target));
        update(&model, slot, target);
        if let Some(ui) = weak.upgrade() {
            ui.set_changed_count(model.iter().filter(|key| key.changed).count() as i32);
        }
    });
    let changes = received.clone();
    let model = keys.clone();
    let weak = ui.as_weak();
    ui.on_restore(move |slot| {
        changes.borrow_mut().push((slot, -1));
        update(&model, slot, key_mapping::identity(slot as usize));
        if let Some(ui) = weak.upgrade() {
            ui.set_changed_count(model.iter().filter(|key| key.changed).count() as i32);
        }
    });
    let changes = received.clone();
    let model = keys.clone();
    let weak = ui.as_weak();
    ui.on_reset(move || {
        changes.borrow_mut().push((-1, -1));
        for slot in 0..20 {
            update(&model, slot, key_mapping::identity(slot as usize));
        }
        if let Some(ui) = weak.upgrade() {
            ui.set_changed_count(0);
        }
    });
    ui.global::<RowScroll>().set_mapping(true);
    ui.show().unwrap();
    window.set_size(slint::PhysicalSize::new(420, 860));
    render(&window, "mapping-420x860");
    click(&window, 70., 210.);
    render(&window, "mapping-picker");
    assert_eq!(ui.get_selected(), 0, "touch must open the first source key");
    click(&window, 156., 420.);
    render(&window, "mapping-numeric-picker");
    click(&window, 65., 475.);
    render(&window, "mapping-assigned");
    assert_eq!(*received.borrow(), [(0, 16)]);
    assert_eq!(ui.get_selected(), -1);
    assert_eq!(keys.row_data(0).unwrap().target_glyph, "1");
    click(&window, 70., 210.);
    render(&window, "before-disable");
    click(&window, 300., 818.);
    render(&window, "mapping-disabled");
    assert_eq!(received.borrow().last(), Some(&(0, 42)));
    assert_eq!(ui.get_selected(), -1);
    click(&window, 70., 210.);
    render(&window, "before-restore");
    click(&window, 100., 818.);
    render(&window, "mapping-restored");
    assert_eq!(received.borrow().last(), Some(&(0, -1)));
    assert_eq!(ui.get_changed_count(), 0);
    click(&window, 70., 210.);
    render(&window, "before-function");
    click(&window, 250., 420.);
    render(&window, "mapping-function-picker");
    click(&window, 65., 475.);
    render(&window, "mapping-function-assigned");
    assert_eq!(received.borrow().last(), Some(&(0, 20)));
    click(&window, 350., 34.);
    render(&window, "mapping-reset");
    assert_eq!(received.borrow().last(), Some(&(-1, -1)));
    assert_eq!(ui.get_changed_count(), 0);
    for (width, height) in [(300, 640), (860, 420), (500, 320)] {
        window.set_size(slint::PhysicalSize::new(width, height));
        render(&window, &format!("mapping-{width}x{height}"));
        ui.set_selected(0);
        render(&window, &format!("picker-{width}x{height}"));
        if width > height && width < 600 {
            click(&window, width as f32 * 0.375, 96.);
            render(&window, "picker-landscape-numbers");
            assert!(
                ui.global::<RowScroll>().get_mapping_choice_content()
                    > ui.global::<RowScroll>().get_mapping_choice_extent(),
                "fixture must overflow before testing scroll"
            );
            let count = received.borrow().len();
            window.dispatch_event(WindowEvent::PointerPressed {
                position: slint::LogicalPosition::new(80., height as f32 - 100.),
                button: PointerEventButton::Left,
            });
            for delta in [15., 30., 45., 60., 75.] {
                let y = height as f32 - 100. - delta;
                window.dispatch_event(WindowEvent::PointerMoved {
                    position: slint::LogicalPosition::new(80., y),
                });
            }
            window.dispatch_event(WindowEvent::PointerReleased {
                position: slint::LogicalPosition::new(80., height as f32 - 175.),
                button: PointerEventButton::Left,
            });
            render(&window, "picker-landscape-scrolled");
            assert_eq!(
                received.borrow().len(),
                count,
                "scrolling must not assign a key"
            );
            assert_eq!(ui.get_selected(), 0);
            assert!(ui.global::<RowScroll>().get_mapping_choice_position() < 0.);
        }
        ui.set_selected(-1);
    }
}
