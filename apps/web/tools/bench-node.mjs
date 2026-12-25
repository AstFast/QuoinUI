// Direct-node measurement of the browser build: no page, no worker, no browser.
//
// Loads the pack the page loads, then reports the boot time and the per-step distribution, which
// is what "frames per second" and "one step spiked" actually mean in the browser.
import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const packPath = process.env.QUOIN_BENCH_PACK;
if (!packPath) throw new Error("Set QUOIN_BENCH_PACK to the directory containing the module and its resources.");
const PACK = path.resolve(packPath);
const MODULE = process.env.QUOIN_BENCH_MODULE ?? "main.mod";
const APP = process.env.QUOIN_BENCH_APP ?? path.parse(MODULE).name;
const STEPS = Number(process.env.STEPS ?? 200);

const glue = await import(pathToFileURL(path.resolve(WEB, "../../out/web-wasm/quoin_web.js")).href);
const bytes = readFileSync(path.resolve(WEB, "../../out/web-wasm/quoin_web_bg.wasm"));
glue.initSync({ module: bytes });

const files = readdirSync(PACK).map((name) => [
  name,
  new Uint8Array(readFileSync(path.join(PACK, name))),
]);

const session = new glue.WebSession();
if (process.env.JIT === "1") session.jitOn();

const stats = () => (session.wasmStats ? Array.from(session.wasmStats()) : []);
const t0 = performance.now();
session.load(APP, MODULE, 240, 320, files, []);
const load = performance.now() - t0;

const jit = session.jitEnabled();
// The A/B switch, after the boot installed a backend: same binary, same pack, one policy per run.
if (process.env.DEMAND === "1") session.jitDemand(true, Number(process.env.SHARE ?? 32));
const step = (ms) => {
  const a = performance.now();
  session.step(ms);
  return performance.now() - a;
};

// One warm step first: the first step pays for whatever the boot deferred.
step(16);
const samples = [];
const traces = [];
const samples_idx = [];
// The page's own rhythm: `step` returns, the browser runs its task queue (where a background
// compile lands), and the next frame is asked for. NOYIELD=1 drops that gap, which measures a host
// that never lets the engine finish anything — useful as a worst case, not as a prediction.
const YIELD = process.env.NOYIELD !== "1";
for (let i = 0; i < STEPS; i++) {
  const before = stats();
  const clockBefore = session.guestClock ? session.guestClock() : 0;
  const dispBefore = session.guestDispatch ? Array.from(session.guestDispatch()) : [0,0,0,0];
  const stepsBefore = session.guestSteps ? session.guestSteps() : 0;
  const dt = step(16);
  const after = stats();
  if (i < 8) console.log("step", i, dt.toFixed(0), "d-compiled", after[0]-before[0], "d-queued", after[1]-before[1], "d-async", after[2]-before[2], "d-defer", after[4]-before[4], "cum", after.join("/"));
  if (dt > 100 && samples_idx.length < 12) console.log("spike", i, dt.toFixed(0), "d-compiled", after[0]-before[0], "d-queued", after[1]-before[1], "d-async", after[2]-before[2], "d-evict", after[3]-before[3], "d-defer", after[4]-before[4]);
  if (dt > 100) samples_idx.push([i, +dt.toFixed(0)]);
  samples.push(dt);
  if (i === Number(process.env.TRACE_AT ?? -1) - 1) session.guestTraceOn(4096);
  if (session.guestSteps) { const d = session.guestDispatch ? Array.from(session.guestDispatch()) : [0,0,0,0]; traces.push([+(session.guestClock() - clockBefore).toFixed(1), Math.round(session.guestSteps() - stepsBefore), +dt.toFixed(1), d[0]-dispBefore[0], d[1]-dispBefore[1]]); }
  if (YIELD) await new Promise((resolve) => setImmediate(resolve));
}

const tail = samples.slice(Math.floor(samples.length * 0.75));
const tailMean = tail.reduce((a, b) => a + b, 0) / tail.length;
// The trend, so "still warming up" and "thrashing forever" are told apart instead of guessed at.
const buckets = [];
const per = Math.max(1, Math.floor(samples.length / 6));
for (let i = 0; i < samples.length; i += per) {
  const part = samples.slice(i, i + per);
  buckets.push(+(part.reduce((a, b) => a + b, 0) / part.length).toFixed(1));
}
samples.sort((a, b) => a - b);
const at = (q) => samples[Math.min(samples.length - 1, Math.floor(q * samples.length))];
const sum = samples.reduce((a, b) => a + b, 0);

console.log(
  JSON.stringify(
    {
      jit,
      load_ms: +load.toFixed(1),
      steps: samples.length,
      step_ms: {
        min: +samples[0].toFixed(2),
        p50: +at(0.5).toFixed(2),
        p90: +at(0.9).toFixed(2),
        p99: +at(0.99).toFixed(2),
        max: +samples[samples.length - 1].toFixed(2),
        mean: +(sum / samples.length).toFixed(2),
      },
      fps_from_mean: +(1000 / (sum / samples.length)).toFixed(1),
      fps_from_p50: +(1000 / at(0.5)).toFixed(1),
      // The last quarter of the run, i.e. what a warmed-up pack does once the regions are cached.
      tail_mean_ms: +tailMean.toFixed(2),
      fps_from_tail: +(1000 / tailMean).toFixed(1),
      // The frame the page would have missed, counted the way a page feels it.
      over_16ms: samples.filter((s) => s > 16.7).length,
      trace: (() => { const f = session.guestTrace ? Array.from(session.guestTrace()) : []; if (f.length < 4) return null; const out = { entry: "0x" + f[0].toString(16), exit: "0x" + f[1].toString(16), steps: f[2], samples: f[3], points: [] }; for (let i = 4; i + 1 < f.length; i += 2) out.points.push([f[i], f[i+1]]); return out; })(),
      trace_ids: session.guestTraceIds ? Array.from(session.guestTraceIds()) : [],
      callbacks: (() => { const f = session.guestCallbacks ? Array.from(session.guestCallbacks()) : []; if (!f.length) return null; const out = { runs: f[0], steps: f[1], max_steps: f[2], safe_points: f[3], heavy: [] }; for (let i = 4; i + 3 < f.length; i += 4) out.heavy.push({ steps: f[i], entry: "0x" + f[i+1].toString(16), exit: "0x" + f[i+2].toString(16), safe_points: f[i+3] }); return out; })(),
      dispatch_final: session.guestDispatch ? Array.from(session.guestDispatch()) : [],
      per_pump: traces,
      over_100ms: samples.filter((s) => s > 100).length,
      stats_final: stats(),
      guest_steps: session.guestSteps ? Math.round(session.guestSteps()) : null,
      churn: (() => { const c = session.wasmChurn ? Array.from(session.wasmChurn()) : []; return { compiled_instructions: c[0], region_calls: c[1], side_exits: c[2], sites: c[3], evicted: c[4], deferred: c[5] }; })(),
      side_exit_sites: (() => { const f = session.wasmSideExits ? Array.from(session.wasmSideExits()) : []; const out = []; for (let i = 0; i + 2 < f.length; i += 3) out.push({ pc: "0x" + f[i].toString(16), page: "0x" + f[i+1].toString(16), count: f[i+2] }); return out; })(),
      heap_mb: +(process.memoryUsage().heapUsed / 1048576).toFixed(1),
      rss_mb: +(process.memoryUsage().rss / 1048576).toFixed(1),
      bucket_mean_ms: buckets,
      spike_steps: samples_idx,
    },
    null,
    2
  )
);
