//! The browser's half of Rynarmic's WebAssembly backend.
//!
//! The kernel publishes `Mem`'s mapped spans as windows whose `host_offset` *is* the page pointer,
//! and installs a runtime built here. Every emitted module imports this module's own linear memory,
//! so a compiled guest load or store is the guest's access — no seeding, no flush, no shadow. The
//! CPU-side runner moves only the register file, `CPSR`, `PC`, the budget and the side-exit record,
//! and it does that through word/byte accessors indexed by absolute address, which is what lets the
//! host answer out of the same memory without ever forming a slice from address zero.

use js_sys::{Array, Function, Map, Object, Reflect, Set, Uint8Array, WebAssembly};
use quoin::wasm::{
    CompileTicket, Compiled, MemoryWords, WasmInstance, WasmLayout, WasmRuntime, WasmRuntimeError,
};
use wasm_bindgen::closure::Closure;
use wasm_bindgen::prelude::wasm_bindgen;
use wasm_bindgen::{JsCast, JsValue};

// One region call per `SVC`/budget boundary: the guest runs hundreds of these per step, so the
// call from this module into the region module's exported `run` is on the hot path. Routing it
// through `js_sys::Function::call2` minted a closure, an `arguments` object and a `handleError`
// frame on every call; this direct trampoline does the same call in one JS function and reports a
// trap as `NaN` so the Rust side can still describe it.
#[wasm_bindgen(inline_js = r#"
let lastRegionRunError = "";
export function __quoin_region_run(run, pc, budget) {
  try {
    return run(pc, budget) >>> 0;
  } catch (error) {
    lastRegionRunError = String((error && error.message) || error);
    return NaN;
  }
}
export function __quoin_region_run_error() {
  return lastRegionRunError;
}
"#)]
extern "C" {
    #[wasm_bindgen(js_name = __quoin_region_run)]
    fn region_run(run: &JsValue, pc: i32, budget: i32) -> f64;
    #[wasm_bindgen(js_name = __quoin_region_run_error)]
    fn region_run_error() -> String;
}

/// The factory the kernel names when it installs the backend.
pub fn factory() -> Box<dyn WasmRuntime> {
    Box::new(WebRuntime {
        pending: Map::new(),
        cancelled: Set::new(Array::new().as_ref()),
        next: 0,
    })
}

/// The host runtime.
///
/// Region compilation goes through `WebAssembly.compile`, which the engine performs off this
/// thread; the promise's resolution drops the finished module into `pending`, and the backend polls
/// for it between turns. The worker keeps interpreting meanwhile, so a compile never stalls the
/// frame (or the audio it produces).
struct WebRuntime {
    /// Finished compiles by ticket id: an `[instance, run]` pair, or an error string.
    pending: Map,
    /// Tickets the backend abandoned. A promise that resolves after that must drop its result
    /// instead of leaving it in `pending` for nobody to poll.
    cancelled: Set,
    next: u64,
}

impl WasmRuntime for WebRuntime {
    /// Never compile on this thread. `instantiate` below is the synchronous form, and the backend's
    /// default is to reach for it once the ticket queue is full — a loading screen emits regions
    /// fast enough to fill it, and one synchronous `WebAssembly.Module` there is a second of a
    /// frozen worker, which the page shows as a 0.2 fps dip that recovers. With the answer `false`
    /// the backend interprets that entry and retries once a ticket lands.
    fn sync_instantiate_allowed(&self) -> bool {
        false
    }

    fn instantiate(
        &mut self,
        module: &[u8],
        _layout: &WasmLayout,
    ) -> Result<Box<dyn WasmInstance>, WasmRuntimeError> {
        let bytes = Uint8Array::new_from_slice(module);
        let compiled = WebAssembly::Module::new(bytes.as_ref()).map_err(describe)?;
        let (instance, run) = build_instance(compiled.as_ref()).map_err(describe)?;
        Ok(Box::new(WebInstance {
            _instance: instance,
            run,
        }))
    }

    fn shared_memory(&self) -> bool {
        true
    }

    fn begin_instantiate(&mut self, module: &[u8], _layout: &WasmLayout) -> Option<CompileTicket> {
        let id = self.next;
        self.next += 1;
        let key = JsValue::from_f64(id as f64);

        let ok_map = self.pending.clone();
        let ok_cancelled = self.cancelled.clone();
        let ok_key = key.clone();
        let on_ok = Closure::wrap(Box::new(move |compiled: JsValue| {
            if ok_cancelled.has(&ok_key) {
                ok_cancelled.delete(&ok_key);
                return;
            }
            let value = match build_instance(&compiled) {
                Ok((instance, run)) => {
                    let pair = Array::new();
                    pair.push(instance.as_ref());
                    pair.push(run.as_ref());
                    JsValue::from(pair)
                }
                Err(error) => JsValue::from_str(&describe(error).to_string()),
            };
            ok_map.set(&ok_key, &value);
        }) as Box<dyn FnMut(JsValue)>);

        let err_map = self.pending.clone();
        let err_cancelled = self.cancelled.clone();
        let err_key = key;
        let on_err = Closure::wrap(Box::new(move |error: JsValue| {
            if err_cancelled.has(&err_key) {
                err_cancelled.delete(&err_key);
                return;
            }
            err_map.set(&err_key, &JsValue::from_str(&describe(error).to_string()));
        }) as Box<dyn FnMut(JsValue)>);

        let bytes = Uint8Array::new_from_slice(module);
        let _ = WebAssembly::compile(bytes.as_ref())
            .then(&on_ok)
            .catch(&on_err);
        // The promise chain owns both callbacks from here.
        on_ok.forget();
        on_err.forget();
        Some(CompileTicket(id))
    }

    fn poll_instantiate(&mut self, ticket: CompileTicket) -> Compiled {
        let key = JsValue::from_f64(ticket.0 as f64);
        let value = self.pending.get(&key);
        if value.is_undefined() {
            return Compiled::Pending;
        }
        self.pending.delete(&key);
        if value.is_string() {
            let message = value
                .as_string()
                .unwrap_or_else(|| "the background compile failed".into());
            return Compiled::Failed(WasmRuntimeError::new(message));
        }
        let pair: Array = value.unchecked_into();
        let instance: WebAssembly::Instance = pair.get(0).unchecked_into();
        let run: Function = pair.get(1).unchecked_into();
        Compiled::Ready(Box::new(WebInstance {
            _instance: instance,
            run,
        }))
    }

    fn cancel_instantiate(&mut self, ticket: CompileTicket) {
        let key = JsValue::from_f64(ticket.0 as f64);
        self.pending.delete(&key);
        // The promise may still resolve; the callback checks this set and drops the result.
        self.cancelled.add(&key);
    }
}

/// Instantiates a compiled module against this module's own memory and finds its `run` export.
fn build_instance(compiled: &JsValue) -> Result<(WebAssembly::Instance, Function), JsValue> {
    let module: WebAssembly::Module = compiled.clone().unchecked_into();
    let imports = Object::new();
    let env = Object::new();
    // The one import the emitter declares. The memory is this module's own, so the emitted code
    // addresses the very bytes `Mem` owns and the runner's accessors reach them by offset.
    Reflect::set(&env, &JsValue::from_str("memory"), &wasm_bindgen::memory())?;
    Reflect::set(&imports, &JsValue::from_str("env"), &env)?;
    let instance = WebAssembly::Instance::new(&module, &imports)?;
    let run: Function = Reflect::get(&instance.exports(), &JsValue::from_str("run"))?.dyn_into()?;
    Ok((instance, run))
}

struct WebInstance {
    /// Kept alive for as long as `run` exists: the exported function closes over its instance.
    _instance: WebAssembly::Instance,
    run: Function,
}

impl MemoryWords for WebInstance {
    fn read_word(&mut self, addr: u32) -> Option<u32> {
        if !in_memory(addr, 4) {
            return None;
        }
        // SAFETY: the kernel's layout offsets are live addresses in this linear memory (its own
        // boxes and `Mem`'s page spans); `in_memory` keeps a stale one from trapping the host.
        Some(unsafe { (addr as *const u32).read_unaligned() })
    }

    fn write_word(&mut self, addr: u32, value: u32) -> bool {
        if !in_memory(addr, 4) {
            return false;
        }
        // SAFETY: as in `read_word`.
        unsafe { (addr as *mut u32).write_unaligned(value) };
        true
    }

    fn read_bytes(&mut self, addr: u32, out: &mut [u8]) -> bool {
        if !in_memory(addr, out.len() as u32) {
            return false;
        }
        // SAFETY: as in `read_word`; `out` is a separate live allocation.
        unsafe {
            core::ptr::copy_nonoverlapping(addr as *const u8, out.as_mut_ptr(), out.len());
        }
        true
    }

    fn write_bytes(&mut self, addr: u32, src: &[u8]) -> bool {
        if !in_memory(addr, src.len() as u32) {
            return false;
        }
        // SAFETY: as in `read_word`; `src` is a separate live allocation.
        unsafe {
            core::ptr::copy_nonoverlapping(src.as_ptr(), addr as *mut u8, src.len());
        }
        true
    }
}

impl WasmInstance for WebInstance {
    fn run(&mut self, pc: u32, budget: u32) -> Result<u32, WasmRuntimeError> {
        let out = region_run(self.run.as_ref(), pc as i32, budget as i32);
        if out.is_nan() {
            return Err(WasmRuntimeError::new(region_run_error()));
        }
        Ok(out as u32)
    }
}

/// `[addr, addr + len)` lies inside the module's current linear memory.
fn in_memory(addr: u32, len: u32) -> bool {
    addr as u64 + len as u64 <= core::arch::wasm32::memory_size(0) as u64 * 65_536
}

fn describe(error: JsValue) -> WasmRuntimeError {
    let text = error
        .dyn_ref::<js_sys::Error>()
        .map(|error| String::from(error.message()))
        .or_else(|| error.as_string())
        .unwrap_or_else(|| format!("{error:?}"));
    WasmRuntimeError::new(text)
}
