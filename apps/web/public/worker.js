// The machine's side of the browser host. The page owns the DOM, the folder picker and the
// AudioContext; this worker owns the wasm session, advances it on its own timer so a long frame
// cannot stall the page, and hands out RGBA frames and PCM chunks by transfer.
//
// When the page is cross-origin isolated it shares a ring buffer with the AudioWorklet; the worker
// writes PCM straight into it and nothing about the audio path goes through the page thread. The
// posted-chunk path is the fallback for a page that cannot allocate a SharedArrayBuffer.
import { BUILD, WASM_BUILD, PROTOCOL, isToWorker } from './protocol.js';
import { AudioBufferBudget } from './audio-buffer.js';
import init, { WebSession, buildId } from './wasm/quoin_web.js';

let wasm = null;
let session = null;
let timer = 0;
let lastGeneration = -1;
let paused = false;

const post = (message, transfer) => self.postMessage({ ...message, protocol: PROTOCOL, build: BUILD }, transfer || []);

const stop = () => {
  if (timer) {
    clearTimeout(timer);
    timer = 0;
  }
};

const fail = (error) => {
  const message = error && error.message ? error.message : String(error);
  stop();
  post({ type: 'error', message });
};

// How a callback paces the guest.
//
// A handset's unit is a 16 ms frame, and the guest advances one turn per frame. This used to hand
// each turn the whole wall time since the last one (`ms = elapsed`, clamped at 250 ms): right
// while the worker kept up (16 ms in, 16 ms of guest out), but one turn that ran long — a scene
// load, a run of region compiles, a GC — made the next ask the guest for that much more work,
// which took that much longer again, and the turn settled on the clamp. From then on the game
// simulated 250 ms per callback while the page showed one picture per callback: about 4 fps for
// the rest of the scene, and 0.2–0.3 fps on a slower machine. Wall time now only fills a small
// lag budget: a turn is at most `MAX_TURN_MS` (enough to absorb timer jitter around 16.7 ms), a
// callback catches up at most `MAX_TURNS_PER_TICK` turns and only while it still has frame time
// left, and older lag is dropped. A slow stretch becomes brief slow motion that recovers as soon
// as the guest does; the work inside one turn never grows with the turn before it.
const TURN_MS = 16;
const MAX_TURN_MS = 20;
const MAX_LAG_MS = 48;
const MAX_TURNS_PER_TICK = 3;

// Fallback buffer: frames rendered ahead at load and the live low-water mark the worklet reports.
// The cost is that sound trails the picture by this much — the usual price of a jitter buffer.
const PREFILL_MS = 80;

// Shared ring layout. The page allocates it, the worklet reads it; keep the three files in step.
// Header (16 i32): read index, write index, missing frames, capacity, reserved,
// playback gate, adaptive target in milliseconds.
const RING_DATA = 64;
const RING_READ = 0;
const RING_WRITE = 1;
const RING_CAPACITY_SLOT = 3;
const RING_CAPACITY = 16384;
// The ring is slaved to the audio device: each pass refills the current deficit towards this
// target. Wall-clock jitter is absorbed by the target, and a difference
// between the device clock and `performance.now` cannot accumulate into periodic dropouts.
const RING_TARGET_MS = 80;
let audioBudget = new AudioBufferBudget();
let lastMissing = 0;
let queuedProduced = 0;
let queuedConsumed = 0;

let lastTick = 0;
// Wall time not yet turned into guest turns, negative when a turn ran slightly ahead. Bounded by
// `MAX_LAG_MS` above, so a stalled tab never replays the seconds it lost as one burst.
let owedMs = 0;
let ring = null;

const attachRing = (sab) => {
  if (!sab) {
    ring = null;
    return;
  }
  const header = new Int32Array(sab, 0, 16);
  const cap = Atomics.load(header, RING_CAPACITY_SLOT) || RING_CAPACITY;
  ring = {
    header,
    cap,
    left: new Float32Array(sab, RING_DATA, cap),
    right: new Float32Array(sab, RING_DATA + cap * 4, cap),
  };
};

const ringDepth = () => {
  const { header, cap } = ring;
  return (Atomics.load(header, RING_WRITE) - Atomics.load(header, RING_READ) + cap) % cap;
};

// The current depth already excludes consumed frames. Refill only its deficit to avoid
// counting the same consumption twice and keeping the ring above its latency target.
const produceRing = () => {
  const { header, cap } = ring;
  const rate = session.audioRate() || 44100;
  const read = Atomics.load(header, RING_READ);
  const depth = (Atomics.load(header, RING_WRITE) - read + cap) % cap;
  const target = Math.min(cap - 1, Math.round((rate * audioBudget.targetMs) / 1000));
  Atomics.store(header, 6, Math.round(audioBudget.targetMs));
  let wanted = target - depth;
  if (wanted <= 0) return;
  const free = cap - 1 - depth;
  if (wanted > free) wanted = free;
  const perMs = rate / 1000;
  // Depth already contains any unfilled fractional millisecond; do not add it a second time.
  const ms = Math.floor(wanted / perMs);
  if (ms < 1) return;
  sendAudio(ms);
};

const produceAudio = () => {
  if (ring) return produceRing();
  const rate = session.audioRate() || 44100;
  const depth = Math.max(0, queuedProduced - queuedConsumed);
  const ms = Math.floor((rate * audioBudget.targetMs / 1000 - depth) / (rate / 1000));
  if (ms > 0) sendAudio(ms);
};

const observeAudio = (now, gapMs) => {
  const missing = ring ? Atomics.load(ring.header, 2) : 0;
  audioBudget.observe(now, gapMs, Math.max(0, missing - lastMissing));
  lastMissing = missing;
};

// The samples are written first and the write index published atomically after, so the reader can
// never see a half-written frame. A full ring drops the freshest frames rather than overwriting
// unread ones: the consumer is behind, and its latency should not grow.
const writeRing = (frames) => {
  const { header, cap, left, right } = ring;
  const write = Atomics.load(header, RING_WRITE);
  const read = Atomics.load(header, RING_READ);
  const free = cap - 1 - ((write - read + cap) % cap);
  const take = Math.min(frames, free);
  if (take <= 0) return;
  const srcLeft = new Float32Array(wasm.memory.buffer, session.audioLeftPtr(), take);
  const srcRight = new Float32Array(wasm.memory.buffer, session.audioRightPtr(), take);
  let at = write;
  let done = 0;
  while (done < take) {
    const run = Math.min(take - done, cap - at);
    left.set(srcLeft.subarray(done, done + run), at);
    right.set(srcRight.subarray(done, done + run), at);
    at = (at + run) % cap;
    done += run;
  }
  Atomics.store(header, RING_WRITE, at);
};

const sendAudio = (ms) => {
  const frames = session.mixAudio(ms);
  if (frames === 0) return;
  if (ring) {
    writeRing(frames);
    return;
  }
  queuedProduced += frames;
  const left = new Float32Array(
    wasm.memory.buffer,
    session.audioLeftPtr(),
    frames,
  ).slice();
  const right = new Float32Array(
    wasm.memory.buffer,
    session.audioRightPtr(),
    frames,
  ).slice();
  post(
    { type: 'audio', left: left.buffer, right: right.buffer, frames },
    [left.buffer, right.buffer],
  );
};

// Hands the page a frame when the guest has presented one. The wasm frame buffer is overwritten
// in place; the page gets its own copy, transferred so posting costs no structured clone.
const postFrameIfNew = () => {
  const generation = session.generation();
  if (generation === lastGeneration) return;
  lastGeneration = generation;
  const width = session.width();
  const height = session.height();
  const len = session.frameLen();
  const pixels = new Uint8ClampedArray(wasm.memory.buffer, session.framePtr(), len).slice();
  post(
    { type: 'frame', pixels: pixels.buffer, width, height, generation },
    [pixels.buffer],
  );
};

const tick = () => {
  timer = 0;
  if (!session || paused) {
    lastTick = 0;
    owedMs = 0;
    timer = setTimeout(tick, TURN_MS);
    return;
  }
  const started = performance.now();
  const elapsed = lastTick === 0 ? TURN_MS : Math.max(started - lastTick, 0);
  lastTick = started;
  owedMs = Math.min(owedMs + elapsed, MAX_LAG_MS);
  let turns = 0;
  try {
    observeAudio(started, elapsed);
    produceAudio();
    do {
      const ms = Math.min(Math.max(owedMs, TURN_MS), MAX_TURN_MS);
      owedMs -= ms;
      session.step(ms);
      if (session.ended()) {
        post({ type: 'ended' });
        return;
      }
      turns += 1;
      observeAudio(performance.now(), performance.now() - started);
      produceAudio();
      postFrameIfNew();
    } while (
      owedMs >= TURN_MS &&
      turns < MAX_TURNS_PER_TICK &&
      performance.now() - started < TURN_MS
    );
    observeAudio(performance.now(), performance.now() - started);
    produceAudio();
  } catch (error) {
    fail(error);
    return;
  }
  // Keep the cadence around one callback per 16 ms; a callback that overran its frame schedules
  // the next one at once instead of compounding the lateness.
  timer = setTimeout(tick, Math.max(0, TURN_MS - (performance.now() - started)));
};

self.onmessage = async (event) => {
  const message = event.data;
  try {
    if (!isToWorker(message)) throw new Error("protocolMismatch");
    switch (message.type) {
      case 'load': {
        if (!wasm) wasm = await init();
        if (WASM_BUILD !== "dev" && buildId() !== WASM_BUILD) throw new Error("wasmMismatch");
        stop();
        session = null;
        lastGeneration = -1;
        paused = false;
        attachRing(message.ring || null);
        const next = new WebSession();
        if (message.jit === false) next.jitOff();
        else next.jitOn();
        next.load(
          message.dir,
          message.module,
          message.width,
          message.height,
          message.files,
          message.saves || [],
          message.fonts && message.fonts.length ? message.fonts : undefined,
          message.platform || "",
          message.carrier || "",
          message.fontMode || "unicode",
        );
        session = next;
        lastTick = 0;
        owedMs = 0;
        audioBudget = new AudioBufferBudget();
        lastMissing = 0;
        queuedProduced = 0;
        queuedConsumed = 0;
        if (ring) {
          // A new game starts with an empty ring: the indices and the silent-frame counter from
          // the previous session mean nothing, and a stale image would be heard first.
          Atomics.store(ring.header, RING_READ, 0);
          Atomics.store(ring.header, RING_WRITE, 0);
          Atomics.store(ring.header, 2, 0);
          Atomics.store(ring.header, 4, 0);
          Atomics.store(ring.header, 6, RING_TARGET_MS);
        }
        post({ type: 'loaded', rate: session.audioRate(), jit: session.jitEnabled() });
        sendAudio(ring ? RING_TARGET_MS : PREFILL_MS);
        tick();
        break;
      }
      case 'pause': {
        paused = !!message.paused;
        lastTick = 0;
        owedMs = 0;
        break;
      }
      case 'press':
        if (session) session.pressWith(message.code, message.modifiers || 0);
        break;
      case 'release':
        if (session) session.releaseWith(message.code, message.modifiers || 0);
        break;
      case 'repeat':
        if (session) session.repeatWith(message.code, message.modifiers || 0);
        break;
      case 'event':
        if (session) session.event(message.evt, message.wp, message.dwp);
        break;
      case 'pointer':
        if (session) session.pointer(message.event, message.x, message.y);
        break;
      case 'buffered': {
        if (!session || ring || paused) break;
        if (message.consumed === undefined || message.consumed < queuedConsumed || message.consumed > queuedProduced) break;
        queuedConsumed = message.consumed;
        produceAudio();
        break;
      }
      case 'saves': {
        const plain = [];
        const transfer = [];
        if (session) {
          for (const pair of session.saveFiles()) {
            plain.push([pair[0], pair[1]]);
            transfer.push(pair[1].buffer);
          }
        }
        post({ type: 'saves', id: message.id, files: plain }, transfer);
        break;
      }
      default:
        break;
    }
  } catch (error) {
    fail(error);
  }
};
