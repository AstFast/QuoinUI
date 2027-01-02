//! Browser host: one imported pack, advanced one animation frame at a time.
//!
//! The page owns the canvas, the folder picker and the clock; this module owns the machine. There
//! is no worker thread to hand it to — wasm32 has none — so [`quoin::session::Driver`] keeps the
//! runtime on the caller's thread and `step` advances one turn of the milliseconds the page hands
//! it. Frames are handed out as RGBA bytes for `putImageData`; the page copies them out in the same
//! tick, so the buffer never outlives a frame.
//!
//! A pack arrives as an array of `[name, Uint8Array]` pairs with names relative to the module's own
//! directory, which is the volume a handset gives the app. Saves stay in memory for now: a page
//! that wants them to survive a reload exports them from the front end.
//!
//! The embedded regional fonts are compiled in with `include_bytes!`. Their `.bbf` files are
//! binary assets and must stay marked `binary` in `.gitattributes`: Git's text/EOL normalisation
//! would drop CR bytes from the bitmap and `Bbf::parse` would reject the face with `BadBitmap`.

#![cfg(target_arch = "wasm32")]

use wasm_bindgen::prelude::*;
use wasm_bindgen::JsCast;

mod wasm_jit;

/// Match the generated bindings and binary to the release that owns them.
#[wasm_bindgen(js_name = buildId)]
pub fn build_id() -> String {
    option_env!("QUOIN_WEB_BUILD").unwrap_or("dev").to_owned()
}

#[wasm_bindgen]
pub struct WebSession {
    driver: Option<quoin::session::Driver>,
    frame: Vec<u8>,
    width: u32,
    height: u32,
    generation: u32,
    audio_left: Vec<f32>,
    audio_right: Vec<f32>,
    /// Whether the next `load` installs the translating backend. On by default: with the
    /// region compiler that no longer compiles on this thread, one pack on one machine measured
    /// 105.9 fps on the backend against 32.7 on the interpreter (300 turns, both 190 frames).
    /// It was off while that backend was the slower of the two; `jitOff` is the A/B now.
    use_jit: bool,
    /// Whether the translating backend was the one installed at boot. A browser build that fell
    /// back to the interpreter answers `false`, which turns "slow" into a question with an answer.
    jit: bool,
}

#[wasm_bindgen]
impl WebSession {
    #[wasm_bindgen(constructor)]
    pub fn new() -> Self {
        console_error_panic_hook::set_once();
        Self {
            driver: None,
            frame: Vec::new(),
            width: 0,
            height: 0,
            generation: 0,
            audio_left: Vec::new(),
            audio_right: Vec::new(),
            use_jit: true,
            jit: false,
        }
    }

    /// Import one pack. `files` is an array of `[name, Uint8Array]`, names relative to `dir`;
    /// `module` is the entry file's name inside that set. The whole set goes to the app's volume
    /// and to the resource store, which mounts the `.mif`/`.bar`/`.par` members and ignores the
    /// rest, exactly as a directory mount does.
    #[wasm_bindgen(js_name = load)]
    pub fn load(
        &mut self,
        dir: &str,
        module: &str,
        width: u32,
        height: u32,
        files: js_sys::Array,
        saves: js_sys::Array,
        fonts: JsValue,
        platform: &str,
        carrier: &str,
        font_mode: &str,
    ) -> Result<(), JsValue> {
        let all = pairs(files)?;
        let saved = pairs(saves)?;
        // BBF faces the page imported, one per AEEFont designator. Installed before the module
        // loads, the same order the desktop CLI uses, so a pack that draws during `AEEMod_Load`
        // already sees the face. No argument (`undefined`) is a run with the built-in face.
        let faces = font_faces(&fonts)?;
        let image = all
            .iter()
            .find(|(name, _)| name.eq_ignore_ascii_case(module))
            .map(|(_, bytes)| bytes.clone())
            .ok_or_else(|| JsValue::from_str(&format!("{module} is not in the imported set")))?;
        // The browser imports the folder, so the sidecar that sits beside the module on a handset
        // is just another entry of the same set. Parse it before boot so convertbmp/scope/slack_fill
        // and the advertised colour depth reach the runtime, not just platform and carrier.
        let sidecar = quoin::compat::path_for(std::path::Path::new(module));
        let sidecar_name = sidecar.to_string_lossy().replace('\\', "/");
        let compat = match all
            .iter()
            .find(|(name, _)| name.eq_ignore_ascii_case(&sidecar_name))
        {
            Some((_, bytes)) => {
                let text = std::str::from_utf8(bytes)
                    .map_err(|error| JsValue::from_str(&format!("{sidecar_name}: {error}")))?;
                quoin::compat::parse(text)
                    .map_err(|error| JsValue::from_str(&format!("{sidecar_name}: {error}")))?
            }
            None => quoin::compat::Compat::default(),
        };
        let platform = Some(platform.trim()).filter(|name| !name.is_empty() && *name != "auto");
        let carrier = Some(carrier.trim()).filter(|name| !name.is_empty() && *name != "auto");
        let pack = quoin::library::MemoryPack {
            dir_name: dir,
            module_name: module,
            image: &image,
            containers: &all,
            files: &all,
            saves: &saved,
            screen: Some((width.clamp(40, 1024) as u16, height.clamp(40, 1024) as u16)),
            platform,
            carrier,
        };
        let use_jit = self.use_jit;
        let font_region = match font_mode {
            "en" => Some(quoin_ui_fonts::Region::English),
            "zh" => Some(quoin_ui_fonts::Region::Chinese),
            "ja" => Some(quoin_ui_fonts::Region::Japanese),
            "ko" => Some(quoin_ui_fonts::Region::Korean),
            _ => None,
        };
        let boot = || {
            quoin::library::boot_from_memory_with_compat(&pack, &compat, |rt| {
                #[cfg(debug_assertions)]
                rt.enable_gl_draw_log(128);
                for (slot, face) in &faces {
                    rt.display.install_face(
                        *slot,
                        quoin::font::Face::Bbf(std::sync::Arc::clone(face)),
                    );
                }
                let keep: Vec<u32> = faces.iter().map(|(slot, _)| *slot).collect();
                quoin_ui_fonts::install_with_region(rt, &keep, font_region);
                if use_jit {
                    rt.cpu.enable_wasm_jit(wasm_jit::factory);
                } else {
                    // A build with `jit` in its features starts on the translating backend, and
                    // on wasm32 that one has no runtime to emit into: naming the interpreter is
                    // the difference between 37 fps and 0.5 for the same pack.
                    rt.cpu.disable_jit();
                }
            })
        };
        let rt = boot().map_err(|error| JsValue::from_str(&error))?;
        self.jit = rt.cpu.jit_enabled();
        // A sound card that cannot be built is a silent run, not a failed one: the picture still
        // works, and the page says nothing was heard rather than refusing the pack.
        self.driver = Some(
            quoin::session::Driver::with_audio(rt, quoin::screen::Format::Rgba8888, 44_100)
                .or_else(|_| {
                    Ok::<_, String>(quoin::session::Driver::new(
                        boot().map_err(|e| e.to_string())?,
                        quoin::screen::Format::Rgba8888,
                    ))
                })
                .map_err(|error| JsValue::from_str(&error))?,
        );
        self.frame.clear();
        self.width = 0;
        self.height = 0;
        self.generation = 0;
        Ok(())
    }

    /// Boot the next pack through the translating backend, which is the default.
    #[wasm_bindgen(js_name = jitOn)]
    pub fn jit_on(&mut self) {
        self.use_jit = true;
    }

    /// Toggle the browser JIT's segmented HLE dispatch path, for a same-binary A/B.
    #[wasm_bindgen(js_name = setInlineHle)]
    pub fn set_inline_hle(&mut self, on: bool) {
        quoin::cpu::jit::set_wasm_inline_hle(on);
    }

    /// Boot the next pack on the interpreter, for the same-machine A/B `--no-jit` gives a run.
    #[wasm_bindgen(js_name = jitOff)]
    pub fn jit_off(&mut self) {
        self.use_jit = false;
    }

    /// Whether the guest is being translated. The interpreter and the wasm backend differ by more
    /// than a constant factor, so a rate reported from a browser needs this beside it.
    #[wasm_bindgen(js_name = jitEnabled)]
    pub fn jit_enabled(&self) -> bool {
        self.jit
    }

    #[cfg(debug_assertions)]
    #[wasm_bindgen(js_name = debugHeapBase)]
    pub fn debug_heap_base(&self) -> u32 {
        self.driver.as_ref().map_or(0, |driver| driver.diagnostic_heap_base())
    }

    #[cfg(debug_assertions)]
    #[wasm_bindgen(js_name = debugHeap)]
    pub fn debug_heap(&self) -> Result<Vec<u8>, JsValue> {
        self.driver.as_ref().map_or_else(|| Ok(Vec::new()), |driver| {
            driver.diagnostic_heap().map_err(|error| JsValue::from_str(&error))
        })
    }

    #[cfg(debug_assertions)]
    #[wasm_bindgen(js_name = debugGlTrace)]
    pub fn debug_gl_trace(&self) -> String {
        self.driver.as_ref().map(|driver| driver.diagnostic_gl_trace()).unwrap_or_default()
    }

    #[cfg(debug_assertions)]
    #[wasm_bindgen(js_name = debugRenderState)]
    pub fn debug_render_state(&self) -> String {
        self.driver.as_ref().map(|driver| driver.diagnostic_render_state()).unwrap_or_default()
    }

    #[cfg(debug_assertions)]
    #[wasm_bindgen(js_name = debugProbeRanges)]
    pub fn debug_probe_ranges(&mut self, ranges: Vec<u32>) {
        if let Some(driver) = self.driver.as_mut() {
            driver.diagnostic_probe_ranges(&ranges);
        }
    }

    #[cfg(debug_assertions)]
    #[wasm_bindgen(js_name = debugWatchRanges)]
    pub fn debug_watch_ranges(&mut self, ranges: Vec<u32>) {
        if let Some(driver) = self.driver.as_mut() {
            driver.diagnostic_watch_ranges(&ranges);
        }
    }

    #[cfg(debug_assertions)]
    #[wasm_bindgen(js_name = debugProbeRows)]
    pub fn debug_probe_rows(&self) -> String {
        self.driver.as_ref().map(|driver| driver.diagnostic_probe_rows()).unwrap_or_default()
    }

    /// Advance `ms` of virtual time. The page calls this once per animation frame.
    pub fn step(&mut self, ms: u32) -> Result<(), JsValue> {
        let Some(driver) = self.driver.as_mut() else {
            return Ok(());
        };
        driver.pump(ms).map_err(|error| JsValue::from_str(&error))?;
        if let Some(frame) = driver.take_frame() {
            self.frame = frame.pixels;
            self.width = frame.width;
            self.height = frame.height;
            self.generation = self.generation.wrapping_add(1);
        }
        Ok(())
    }

    /// Where the last published RGBA frame starts. The page must copy it before the next `step`.
    #[wasm_bindgen(js_name = framePtr)]
    pub fn frame_ptr(&self) -> usize {
        self.frame.as_ptr() as usize
    }

    #[wasm_bindgen(js_name = frameLen)]
    pub fn frame_len(&self) -> usize {
        self.frame.len()
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    /// The browser backend's counters, or an empty array when the interpreter is running.
    ///
    /// Diagnostic for measuring outside a browser: `[compiled, queued, async_ready, evicted,
    /// deferred, blocks]`. `compiled - async_ready` is the number of regions built on this thread,
    /// which is the one number that has to stay at zero for a frame to keep its budget.
    #[wasm_bindgen(js_name = wasmStats)]
    pub fn wasm_stats(&self) -> Vec<u32> {
        self.driver
            .as_ref()
            .and_then(|driver| driver.wasm_counters())
            .map(|counters| counters.to_vec())
            .unwrap_or_default()
    }

    /// Choose what the browser backend spends its compiles on: every entry it meets, or the ones
    /// the guest keeps returning to (one entry in `share` of the demand distribution).
    ///
    /// The A/B switch for "which entries are worth a module": `on = false` is the policy that was
    /// always there, `on = true` is the demand policy, and both run in the same binary so the two
    /// arms differ by nothing but the choice.
    #[wasm_bindgen(js_name = jitDemand)]
    pub fn jit_demand(&mut self, on: bool, share: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.set_wasm_demand(on, share.max(1) as usize);
        }
    }

    /// What the work actually split into: `[instructions compiled, region calls, side exits, side
    /// exit sites, evicted, deferred]`.
    ///
    /// Diagnostics for a headless run. `instructions compiled` against the guest's own step count
    /// is the share that ran translated, and `side exits` against `region calls` is how often a
    /// module had to hand control back — which is where a translated run loses its advantage.
    #[wasm_bindgen(js_name = wasmChurn)]
    pub fn wasm_churn(&self) -> Vec<u32> {
        self.driver
            .as_ref()
            .and_then(|driver| driver.wasm_churn())
            .map(|churn| churn.to_vec())
            .unwrap_or_default()
    }

    /// The sites the compiled code hands control back from, as flat `(pc, page, count)` triples,
    /// hottest first. A page that keeps appearing is a window the layout does not declare.
    #[wasm_bindgen(js_name = wasmSideExits)]
    pub fn wasm_side_exits(&self) -> Vec<u32> {
        self.driver
            .as_ref()
            .map(|driver| driver.wasm_side_exits())
            .unwrap_or_default()
    }

    /// Guest instructions retired so far. The denominator a rate needs: the same virtual
    /// milliseconds can hold very different amounts of work.
    #[wasm_bindgen(js_name = guestSteps)]
    pub fn guest_steps(&self) -> f64 {
        self.driver
            .as_ref()
            .map(|driver| driver.guest_steps())
            .unwrap_or(0.0)
    }

    /// Arms the single-callback trace: the heaviest callback of the following pumps is sampled at
    /// every safe point, up to `limit` samples.
    ///
    /// A safe point is where the virtual clock is charged, so the samples say directly whether the
    /// clock moved while the guest ran — which is the difference between "the guest really ran
    /// three times the instructions" and "the charge is what is wrong".
    #[wasm_bindgen(js_name = guestTraceOn)]
    pub fn guest_trace_on(&mut self, limit: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.arm_trace(limit.max(1) as usize);
        }
    }

    /// The host call each traced sample was taken at, in the same order as `guestTrace`'s points.
    ///
    /// This is the identity a reader needs: a callback entered at the same address cannot make a
    /// different first host call unless something it read differs, so the sequence says whether two
    /// backends ran the guest down different paths or reported the same path differently.
    #[wasm_bindgen(js_name = guestTraceIds)]
    pub fn guest_trace_ids(&self) -> Vec<u32> {
        self.driver
            .as_ref()
            .map(|driver| driver.trace_ids())
            .unwrap_or_default()
    }

    /// The name of a host call by id, so a traced sequence can be read rather than decoded.
    #[wasm_bindgen(js_name = hleLabel)]
    pub fn hle_label(&self, id: u32) -> String {
        quoin::abi::label(id).to_string()
    }
    #[wasm_bindgen(js_name = guestTrace)]
    pub fn guest_trace(&self) -> Vec<u32> {
        let Some(driver) = self.driver.as_ref() else {
            return Vec::new();
        };
        let (entry, exit, steps, samples) = driver.trace();
        let mut flat = vec![
            entry,
            exit,
            steps.min(u32::MAX as u64) as u32,
            samples.len() as u32,
        ];
        for [since, clock] in samples {
            flat.push(since);
            flat.push(clock);
        }
        flat
    }

    /// The guest's virtual clock, in milliseconds.
    ///
    /// Virtual time is charged two ways — deadlines the pump jumps to, and
    /// [`INSTR_PER_MS`](quoin::runtime::INSTR_PER_MS) instructions per millisecond at every host
    /// call — so the same requested turn can buy very different amounts of guest work. Reading it
    /// beside the step count is what separates "the same work ran slower" from "time moved".
    #[wasm_bindgen(js_name = guestClock)]
    pub fn guest_clock(&self) -> f64 {
        self.driver
            .as_ref()
            .map(|driver| driver.clock_ms() as f64)
            .unwrap_or(0.0)
    }

    /// Deliveries every pump so far made, as `[events, callbacks, unhandled, milliseconds]`.
    ///
    /// The count that decides how much guest work a virtual millisecond actually contains: the
    /// clock is charged at every delivery, so two runs whose delivery counts differ are not doing
    /// the same thing however equal their requested frames were.
    #[wasm_bindgen(js_name = guestDispatch)]
    pub fn guest_dispatch(&self) -> Vec<u32> {
        self.driver
            .as_ref()
            .map(|driver| driver.dispatched().to_vec())
            .unwrap_or_default()
    }

    /// Per-callback accounting, for a run that has to explain where its instructions went.
    ///
    /// The head is `[runs, total steps, heaviest steps, safe points]`; after it come up to eight
    /// heavy callbacks as `[steps, entry pc, exit pc, safe points]`, heaviest first. A callback that
    /// is far heavier under one backend than the other is the difference between "the same work ran
    /// slower" and "the guest was asked to do something else".
    #[wasm_bindgen(js_name = guestCallbacks)]
    pub fn guest_callbacks(&self) -> Vec<u32> {
        let Some(driver) = self.driver.as_ref() else {
            return Vec::new();
        };
        let stats = driver.call_stats();
        let sat = |value: u64| value.min(u32::MAX as u64) as u32;
        let mut flat = vec![
            sat(stats.runs),
            sat(stats.steps),
            sat(stats.max_steps),
            sat(stats.safe_points),
        ];
        for run in stats.heaviest() {
            flat.extend_from_slice(&[
                sat(run.steps),
                run.entry_pc,
                run.exit_pc,
                sat(run.safe_points),
            ]);
        }
        flat
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    /// Bumped whenever `framePtr` changed; a page that draws only on a change skips the copy.
    pub fn generation(&self) -> u32 {
        self.generation
    }

    pub fn ended(&self) -> bool {
        self.driver.as_ref().is_some_and(|driver| driver.ended())
    }

    pub fn loaded(&self) -> bool {
        self.driver.is_some()
    }

    /// Render the audio `ms` of virtual time owes. Returns the frame count; 0 means the run is
    /// silent (no mixer could be built). The two buffers are interleaved by the caller.
    #[wasm_bindgen(js_name = mixAudio)]
    pub fn mix_audio(&mut self, ms: u32) -> u32 {
        let Some(driver) = self.driver.as_mut() else {
            return 0;
        };
        driver.mix_audio(ms, &mut self.audio_left, &mut self.audio_right) as u32
    }

    #[wasm_bindgen(js_name = audioLeftPtr)]
    pub fn audio_left_ptr(&self) -> usize {
        self.audio_left.as_ptr() as usize
    }

    #[wasm_bindgen(js_name = audioRightPtr)]
    pub fn audio_right_ptr(&self) -> usize {
        self.audio_right.as_ptr() as usize
    }

    #[wasm_bindgen(js_name = audioRate)]
    pub fn audio_rate(&self) -> i32 {
        self.driver.as_ref().map_or(0, |driver| driver.audio_rate())
    }

    /// The files the app wrote this run as `[name, Uint8Array]` pairs. The page downloads them
    /// before the pack is replaced.
    #[wasm_bindgen(js_name = saveFiles)]
    pub fn save_files(&self) -> js_sys::Array {
        let out = js_sys::Array::new();
        let Some(driver) = self.driver.as_ref() else {
            return out;
        };
        for (name, bytes) in driver.save_files() {
            let pair = js_sys::Array::new();
            pair.push(&JsValue::from_str(&name));
            pair.push(&js_sys::Uint8Array::from(bytes.as_slice()));
            out.push(&pair);
        }
        out
    }

    pub fn press(&mut self, code: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.press_with(code, 0);
        }
    }

    /// A key press carrying the `KB_*` modifier bits the browser reported.
    #[wasm_bindgen(js_name = pressWith)]
    pub fn press_with(&mut self, code: u32, modifiers: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.press_with(code, modifiers);
        }
    }

    pub fn release(&mut self, code: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.release_with(code, 0);
        }
    }

    /// A key release carrying the same modifier bits as its press.
    #[wasm_bindgen(js_name = releaseWith)]
    pub fn release_with(&mut self, code: u32, modifiers: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.release_with(code, modifiers);
        }
    }

    /// One browser auto-repeat, forwarded as `EVT_KEY` with `KB_AUTOREPEAT`.
    #[wasm_bindgen(js_name = repeatWith)]
    pub fn repeat_with(&mut self, code: u32, modifiers: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.repeat_with(code, modifiers);
        }
    }

    pub fn event(&mut self, evt: u32, wp: u32, dwp: u32) {
        if let Some(driver) = self.driver.as_mut() {
            driver.event(evt, wp, dwp);
        }
    }

    /// One pointer event in guest pixels (`EVT_POINTER_DOWN`/`MOVE`/`UP`).
    #[wasm_bindgen(js_name = pointer)]
    pub fn pointer(&mut self, event: u32, x: i32, y: i32) -> Result<(), JsValue> {
        if let Some(driver) = self.driver.as_mut() {
            driver
                .contact(event, x, y)
                .map_err(|error| JsValue::from_str(&error))?;
        }
        Ok(())
    }
}

/// One `[name, Uint8Array]` pair per entry, as the page's OPFS/IndexedDB layer hands them over.
/// Read the `[designator, bytes]` list a load names: one BBF per AEEFont it installs.
fn font_faces(value: &JsValue) -> Result<Vec<(u32, std::sync::Arc<quoin::bbf::Bbf>)>, JsValue> {
    let mut out = Vec::new();
    if value.is_undefined() || value.is_null() {
        return Ok(out);
    }
    let array: js_sys::Array = value
        .clone()
        .dyn_into()
        .map_err(|_| JsValue::from_str("fonts must be an array of [designator, bytes] pairs"))?;
    for item in array.iter() {
        let pair: js_sys::Array = item
            .dyn_into()
            .map_err(|_| JsValue::from_str("each font entry must be a [designator, bytes] pair"))?;
        let slot = pair
            .get(0)
            .as_f64()
            .ok_or_else(|| JsValue::from_str("a font entry has no designator"))?
            as u32;
        let bytes = js_sys::Uint8Array::new(&pair.get(1)).to_vec();
        let face = quoin::bbf::Bbf::parse(&bytes)
            .map_err(|error| JsValue::from_str(&format!("font {slot:#06x}: {error}")))?;
        out.push((slot, std::sync::Arc::new(face)));
    }
    Ok(out)
}

/// Convert a TrueType/OpenType face into a BBF at `size` pixels — the conversion
/// `quoin --make-bbf` runs, for a browser that cannot rasterize a font any other way.
#[wasm_bindgen(js_name = makeBbf)]
pub fn make_bbf(ttf: &[u8], size: u16) -> Result<Vec<u8>, JsValue> {
    let options = quoin::makebbf::Options {
        size,
        ..Default::default()
    };
    let (bytes, _report) = quoin::makebbf::from_ttf(ttf, &options)
        .map_err(|error| JsValue::from_str(&error))?;
    Ok(bytes)
}

/// Parse a BBF container and report what it holds, so the page can validate a native face before
/// storing it and show the cell height it was built for.
#[wasm_bindgen(js_name = bbfInfo)]
pub fn bbf_info(bytes: &[u8]) -> Result<js_sys::Object, JsValue> {
    let face = quoin::bbf::Bbf::parse(bytes)
        .map_err(|error| JsValue::from_str(&error.to_string()))?;
    let header = face.header();
    let out = js_sys::Object::new();
    for (key, value) in [
        ("version", header.version as f64),
        ("width", header.width as f64),
        ("height", face.height() as f64),
        ("glyphs", face.glyph_count() as f64),
        ("ascent", face.ascent() as f64),
        ("descent", face.descent() as f64),
    ] {
        let _ = js_sys::Reflect::set(&out, &JsValue::from_str(key), &JsValue::from_f64(value));
    }
    Ok(out)
}

/// The AEEFont designators a page can fill, as `[name, id]` pairs.
#[wasm_bindgen(js_name = fontSlots)]
pub fn font_slots() -> js_sys::Array {
    let out = js_sys::Array::new();
    for (name, id) in [
        ("normal", quoin::abi::generated::AEE_FONT_NORMAL),
        ("bold", quoin::abi::generated::AEE_FONT_BOLD),
        ("large", quoin::abi::generated::AEE_FONT_LARGE),
    ] {
        let pair = js_sys::Array::new();
        pair.push(&JsValue::from_str(name));
        pair.push(&JsValue::from_f64(id as f64));
        out.push(&pair);
    }
    out
}

fn pairs(array: js_sys::Array) -> Result<Vec<(String, Vec<u8>)>, JsValue> {
    let mut out = Vec::with_capacity(array.length() as usize);
    for item in array.iter() {
        let pair: js_sys::Array = item
            .dyn_into()
            .map_err(|_| JsValue::from_str("each entry must be a [name, bytes] pair"))?;
        let name = pair
            .get(0)
            .as_string()
            .ok_or_else(|| JsValue::from_str("an entry has no name"))?;
        let bytes = js_sys::Uint8Array::new(&pair.get(1)).to_vec();
        out.push((name, bytes));
    }
    Ok(out)
}

impl Default for WebSession {
    fn default() -> Self {
        Self::new()
    }
}
