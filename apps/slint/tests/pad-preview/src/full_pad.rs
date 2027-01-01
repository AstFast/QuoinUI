use crate::{
    key_mapping, pad_layout,
    tests::{MobileWindow, PadEditorRegistry, PadKey, PadRegistry},
};
use slint::platform::{
    software_renderer::{MinimalSoftwareWindow, RepaintBufferType},
    WindowEvent,
};
use slint::{ComponentHandle, ModelRc, VecModel};
use std::{cell::RefCell, collections::BTreeMap, rc::Rc};
type Bounds = (f32, f32, f32, f32);
struct Platform(Rc<MinimalSoftwareWindow>);
impl slint::platform::Platform for Platform {
    fn create_window_adapter(
        &self,
    ) -> Result<Rc<dyn slint::platform::WindowAdapter>, slint::PlatformError> {
        Ok(self.0.clone())
    }
}
fn render(window: &MinimalSoftwareWindow, ui: &MobileWindow) {
    for _ in 0..3 {
        slint::platform::update_timers_and_animations();
        ui.global::<PadRegistry>()
            .set_tick(ui.global::<PadRegistry>().get_tick() + 1);
        let size = window.size();
        let mut buffer = slint::SharedPixelBuffer::<slint::Rgb8Pixel>::new(size.width, size.height);
        window.request_redraw();
        window.draw_if_needed(|renderer| {
            renderer.render(buffer.make_mut_slice(), size.width as usize);
        });
    }
}
fn capture(window: &MinimalSoftwareWindow, name: &str) {
    let Some(directory) = std::env::var_os("QUOIN_PAD_SCREENSHOTS") else {
        return;
    };
    let size = window.size();
    let mut pixels = slint::SharedPixelBuffer::<slint::Rgb8Pixel>::new(size.width, size.height);
    window.request_redraw();
    window.draw_if_needed(|renderer| {
        renderer.render(pixels.make_mut_slice(), size.width as usize);
    });
    let mut ppm = format!("P6\n{} {}\n255\n", size.width, size.height).into_bytes();
    for p in pixels.as_slice() {
        ppm.extend_from_slice(&[p.r, p.g, p.b]);
    }
    let dir = std::path::PathBuf::from(directory);
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join(format!("{name}.ppm")), ppm).unwrap();
}
fn synthetic_frame() -> slint::Image {
    let mut pixels = slint::SharedPixelBuffer::<slint::Rgba8Pixel>::new(240, 320);
    for (i, p) in pixels.make_mut_slice().iter_mut().enumerate() {
        let (x, y) = (i % 240, i / 240);
        *p = if x % 40 == 0 || y % 40 == 0 {
            slint::Rgba8Pixel::new(80, 140, 180, 255)
        } else {
            slint::Rgba8Pixel::new(18 + (x / 4) as u8, 38 + (y / 5) as u8, 65, 255)
        };
    }
    slint::Image::from_rgba8(pixels)
}
fn normalized(r: Bounds, c: Bounds) -> [f32; 4] {
    [(r.0 - c.0) / c.2, (r.1 - c.1) / c.3, r.2 / c.2, r.3 / c.3]
}
#[test]
fn full_mobile_game_and_editor_use_identical_key_geometry() {
    let window = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(Platform(window.clone()))).unwrap();
    let ui = MobileWindow::new().unwrap();
    let live = Rc::new(RefCell::new(BTreeMap::<i32, Bounds>::new()));
    let preview = Rc::new(RefCell::new(BTreeMap::<i32, Bounds>::new()));
    let map = live.clone();
    ui.global::<PadRegistry>()
        .on_region(move |code, x, y, w, h, _| {
            map.borrow_mut().insert(code, (x, y, w, h));
        });
    let map = preview.clone();
    ui.global::<PadEditorRegistry>()
        .on_region(move |code, x, y, w, h| {
            map.borrow_mut().insert(code, (x, y, w, h));
        });
    let keys = key_mapping::SOURCES
        .into_iter()
        .enumerate()
        .map(|(i, code)| PadKey {
            code: code as i32,
            label: key_mapping::target(code).unwrap().glyph.into(),
            shown: i != 19,
            alpha: 0.8,
            cx: match i {
                0 | 1 => 0.5,
                2 => 0.25,
                3 => 0.75,
                _ => {
                    if i % 2 == 0 {
                        0.03
                    } else {
                        0.97
                    }
                }
            },
            cy: match i {
                0 => 0.25,
                1 => 0.75,
                2 | 3 => 0.5,
                _ => {
                    if i % 3 == 0 {
                        0.03
                    } else {
                        0.97
                    }
                }
            },
            scale: if i < 4 {
                1.0
            } else if i % 2 == 0 {
                0.6
            } else {
                1.8
            },
        })
        .collect::<Vec<_>>();
    ui.set_pad_buttons(ModelRc::new(VecModel::from(keys)));
    ui.set_custom_pad(true);
    ui.set_pad_visible(true);
    ui.set_selected_scale(100.);
    ui.set_selected_alpha(80.);
    ui.set_selected_shown(true);
    ui.set_pad_selected(0);
    ui.set_playing(true);
    ui.set_frame(slint::Image::from_rgba8(slint::SharedPixelBuffer::new(
        240, 320,
    )));
    ui.set_frame_width(240);
    ui.set_frame_height(320);
    ui.show().unwrap();
    for (width, height, dpi, top, bottom, left, right) in [
        (420, 860, 1., 0., 0., 0., 0.),
        (1080, 2400, 2.75, 28., 24., 0., 0.),
        (860, 420, 1., 0., 18., 28., 0.),
        (300, 480, 1., 24., 24., 0., 0.),
    ] {
        window.dispatch_event(WindowEvent::ScaleFactorChanged { scale_factor: dpi });
        window.set_size(slint::PhysicalSize::new(width, height));
        i_slint_core::window::WindowInner::from_pub(ui.window()).set_window_item_safe_area(
            i_slint_core::lengths::LogicalEdges::new(top, bottom, left, right),
        );
        ui.set_pixel_ratio(dpi);
        ui.set_pad_orientation(i32::from(width > height));
        for mode in 0..2 {
            ui.set_pad_mode(mode);
            for show_input in [false, true] {
                ui.set_show_keys(show_input);
                ui.set_pad_editing(false);
                live.borrow_mut().clear();
                render(&window, &ui);
                let actual = live.borrow().clone();
                let center = |index: usize| {
                    let r = actual[&(key_mapping::SOURCES[index] as i32)];
                    (r.0 + r.2 / 2., r.1 + r.3 / 2.)
                };
                let cw = (center(3).0 - center(2).0) * 2.;
                let ch = (center(1).1 - center(0).1) * 2.;
                let canvas = (center(0).0 - cw / 2., center(2).1 - ch / 2., cw, ch);
                let expected = (
                    width as f32 / dpi - 16. - left - right,
                    if mode == 0 {
                        194.
                    } else {
                        height as f32 / dpi - top - bottom - 14.
                    },
                );
                assert!((cw-expected.0).abs()<1. && (ch-expected.1).abs()<1.,"actual viewport differs from host geometry: host={width}x{height} dpi={dpi} input={show_input}, actual={canvas:?}, expected={expected:?}");
                ui.set_pad_editing(true);
                preview.borrow_mut().clear();
                render(&window, &ui);
                let editor = preview.borrow();
                let pc = editor[&0];
                for code in key_mapping::SOURCES.into_iter().take(19).map(|v| v as i32) {
                    let a = normalized(actual[&code], canvas);
                    let b = normalized(editor[&code], pc);
                    for (x, y) in a.into_iter().zip(b) {
                        assert!((x-y).abs()<0.001,"host={width}x{height} dpi={dpi} insets={top}/{bottom} input={show_input} code={code:x}, game={canvas:?}/{:?}, editor={pc:?}/{:?}, normalized={a:?}/{b:?}",actual[&code],editor[&code]);
                    }
                }
            }
        }
    }
}

#[test]
fn preset_display_modes_keep_legacy_area_and_overlay_preserves_game_canvas() {
    let window = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(Platform(window.clone()))).unwrap();
    let ui = MobileWindow::new().unwrap();
    ui.set_playing(true);
    ui.set_hud(false);
    ui.set_custom_pad(false);
    ui.set_frame(synthetic_frame());
    ui.set_frame_width(240);
    ui.set_frame_height(320);
    let area = Rc::new(RefCell::new((0., 0.)));
    let seen = area.clone();
    ui.on_pointer(move |_, _, _, w, h| *seen.borrow_mut() = (w, h));
    let live = Rc::new(RefCell::new(BTreeMap::<i32, Bounds>::new()));
    let regions = live.clone();
    ui.global::<PadRegistry>()
        .on_region(move |c, x, y, w, h, _| {
            if c > 0 {
                regions.borrow_mut().insert(c, (x, y, w, h));
            }
        });
    ui.show().unwrap();
    for (w, h) in [(420, 860), (860, 420)] {
        window.set_size(slint::PhysicalSize::new(w, h));
        for preset in 0..3 {
            ui.set_pad_layout(preset);
            for scale in [80., 100., 130.] {
                ui.set_pad_scale(scale);
                let keys =
                    pad_layout::Layouts::default().active(usize::from(w > h), preset, scale, 65.);
                ui.set_pad_buttons(ModelRc::new(VecModel::from(
                    keys.iter()
                        .enumerate()
                        .map(|(i, k)| PadKey {
                            code: pad_layout::CODES[i] as i32,
                            label: pad_layout::LABELS[i].into(),
                            cx: k.x,
                            cy: k.y,
                            scale: k.scale,
                            alpha: k.opacity,
                            shown: k.visible,
                        })
                        .collect::<Vec<_>>(),
                )));
                for mode in 0..2 {
                    ui.set_pad_mode(mode);
                    for monitor in [false, true] {
                        ui.set_show_keys(monitor);
                        for visible in [false, true] {
                            ui.set_pad_visible(visible);
                            live.borrow_mut().clear();
                            render(&window, &ui);
                            window.dispatch_event(WindowEvent::PointerPressed {
                                position: slint::LogicalPosition::new(w as f32 / 2., 80.),
                                button: slint::platform::PointerEventButton::Left,
                            });
                            window.dispatch_event(WindowEvent::PointerReleased {
                                position: slint::LogicalPosition::new(w as f32 / 2., 80.),
                                button: slint::platform::PointerEventButton::Left,
                            });
                            if preset == 0 && scale == 100. && !monitor && visible {
                                capture(&window, &format!("preset-{w}x{h}-mode{mode}"));
                            }
                            let bounds = *area.borrow();
                            let expected_height = h as f32
                                - 14.
                                - if mode == 0 {
                                    (if monitor { 28. } else { 0. })
                                        + if visible {
                                            194. * scale / 100. + 12.
                                        } else {
                                            0.
                                        }
                                } else {
                                    0.
                                };
                            assert!((bounds.0-(w as f32-16.)).abs()<1. && (bounds.1-expected_height).abs()<1., "mode={mode} preset={preset} scale={scale} monitor={monitor} pad={visible} host={w}x{h} canvas={bounds:?} expected height={expected_height}");
                            assert_eq!(
                                live.borrow().len(),
                                if !visible {
                                    0
                                } else if preset == 1 {
                                    8
                                } else {
                                    20
                                }
                            );
                        }
                    }
                }
            }
        }
    }
    ui.set_playing(false);
    ui.set_page(1);
    ui.set_settings_tab(2);
    ui.set_pad_mode(1);
    window.set_size(slint::PhysicalSize::new(420, 860));
    render(&window, &ui);
    capture(&window, "controller-settings");
}
