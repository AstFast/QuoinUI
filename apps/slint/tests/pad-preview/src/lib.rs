#[cfg(test)]
mod tests {
    use slint::platform::software_renderer::{MinimalSoftwareWindow, RepaintBufferType};
    use slint::{ComponentHandle, ModelRc, VecModel};
    use std::{cell::RefCell, collections::BTreeMap, rc::Rc};

    slint::include_modules!();

    struct Platform(Rc<MinimalSoftwareWindow>);
    impl slint::platform::Platform for Platform {
        fn create_window_adapter(
            &self,
        ) -> Result<Rc<dyn slint::platform::WindowAdapter>, slint::PlatformError> {
            Ok(self.0.clone())
        }
    }

    type Bounds = (f32, f32, f32, f32);

    fn draw(window: &MinimalSoftwareWindow, ui: &PadPreviewTestWindow) {
        for _ in 0..3 {
            slint::platform::update_timers_and_animations();
            let size = window.size();
            let mut pixels =
                slint::SharedPixelBuffer::<slint::Rgb8Pixel>::new(size.width, size.height);
            ui.global::<PadRegistry>()
                .set_tick(ui.global::<PadRegistry>().get_tick() + 1);
            window.request_redraw();
            window.draw_if_needed(|renderer| {
                renderer.render(pixels.make_mut_slice(), size.width as usize);
            });
        }
    }

    fn normalized(rect: Bounds, canvas: Bounds) -> [f32; 4] {
        [
            (rect.0 - canvas.0) / canvas.2,
            (rect.1 - canvas.1) / canvas.3,
            rect.2 / canvas.2,
            rect.3 / canvas.3,
        ]
    }

    #[test]
    fn preview_matches_live_key_rectangles_at_edges_and_size_limits() {
        let window = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
        slint::platform::set_platform(Box::new(Platform(window.clone()))).unwrap();
        let ui = PadPreviewTestWindow::new().unwrap();
        let live = Rc::new(RefCell::new(BTreeMap::<i32, Bounds>::new()));
        let preview = Rc::new(RefCell::new(BTreeMap::<i32, Bounds>::new()));
        let regions = live.clone();
        ui.global::<PadRegistry>()
            .on_region(move |code, x, y, w, h, _| {
                regions.borrow_mut().insert(code, (x, y, w, h));
            });
        let regions = preview.clone();
        ui.global::<PadEditorRegistry>()
            .on_region(move |code, x, y, w, h| {
                regions.borrow_mut().insert(code, (x, y, w, h));
            });
        let keys: Vec<_> = (0..20)
            .map(|i| PadKey {
                code: 100 + i,
                label: i.to_string().into(),
                shown: true,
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
            .collect();
        ui.set_keys(ModelRc::new(VecModel::from(keys)));
        ui.show().unwrap();
        for (width, height) in [(420, 860), (860, 420), (300, 480), (1200, 700)] {
            for show_input in [false, true] {
                window.set_size(slint::PhysicalSize::new(width, height));
                ui.set_show_input(show_input);
                ui.set_orientation(i32::from(width > height));
                ui.set_editing(false);
                draw(&window, &ui);
                let actual = live.borrow().clone();
                let centre = |code| {
                    let r = actual[&code];
                    (r.0 + r.2 / 2.0, r.1 + r.3 / 2.0)
                };
                let canvas_width = (centre(103).0 - centre(102).0) * 2.0;
                let canvas_height = (centre(101).1 - centre(100).1) * 2.0;
                let canvas = (
                    centre(100).0 - canvas_width / 2.0,
                    centre(102).1 - canvas_height / 2.0,
                    canvas_width,
                    canvas_height,
                );
                for swapped in [false, true] {
                    if swapped && width.max(height) < 600 {
                        continue;
                    }
                    let (host_width, host_height) = if swapped {
                        (height, width)
                    } else {
                        (width, height)
                    };
                    window.set_size(slint::PhysicalSize::new(host_width, host_height));
                    ui.set_editing(true);
                    draw(&window, &ui);
                    let editor = preview.borrow();
                    let preview_canvas = editor[&0];
                    assert!((preview_canvas.2 / preview_canvas.3 - canvas_width / canvas_height).abs() < 0.001,
                        "{width}x{height}, input={show_input}, swapped={swapped}: live canvas={canvas:?}, editor canvas={preview_canvas:?}");
                    for (&code, &rect) in &actual {
                        for (a, b) in normalized(rect, canvas)
                            .into_iter()
                            .zip(normalized(editor[&code], preview_canvas))
                        {
                            assert!((a - b).abs() < 0.001, "{width}x{height}, input={show_input}, swapped={swapped}, key={code}: live={a}, preview={b}");
                        }
                    }
                }
            }
        }
    }
}

#[cfg(test)]
#[path="../../../src/key_mapping.rs"]
mod key_mapping;
#[cfg(test)]
#[path="../../../src/input.rs"]
mod input;
#[cfg(test)]
#[path="../../../src/resolution.rs"]
mod resolution;
#[cfg(test)]
mod mapping_ui;

#[cfg(test)]
mod full_pad;

#[cfg(test)]
#[path="../../../src/pad_layout.rs"]
mod pad_layout;
