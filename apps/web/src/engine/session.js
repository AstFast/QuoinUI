import { runtimeLog } from '../shared/runtime-log.js';
import { isFromWorker, sendToWorker } from "../../public/protocol.js";
import { makeZip } from "../storage/save-archive.js";
import { keyOf, cacheDirName } from "../storage/paths.js";
import { withTimeout as bounded } from "../shared/timeout.js";

export function createEngine({ library, translate, download }, platform = globalThis) {
  const { store, opfs, cachePack, readPackCache, loadSaved, persistSaves, allPacks, allSaves, allFonts, announceChange } = library;
  const { navigator, document, Worker, AudioContext, AudioWorkletNode } = platform;
  const window = platform.window || platform;
  const self = platform;
  const URL = platform.URL || globalThis.URL;
  const performance = platform.performance || globalThis.performance;
  const addEventListenerHost = platform;
  const addEventListener = (...args) => platform.addEventListener(...args);
  const setTimeout = (...args) => platform.setTimeout(...args);
  const clearTimeout = (...args) => platform.clearTimeout(...args);
  const setInterval = (...args) => platform.setInterval(...args);
  const clearInterval = (...args) => platform.clearInterval(...args);
  const withTimeout = (promise, ms, what) => bounded(promise, ms, what, platform);
  const T = translate;
  let disposed = false;
  function forgetPack(meta) { return mutatePack(meta.key, () => library.forgetPack(meta)); }
  function deleteSaves(key) { return mutatePack(key, () => library.deleteSaves(key)); }
  const RING_CAPACITY = 16384;
  const audioRing =
    self.crossOriginIsolated && typeof SharedArrayBuffer === "function"
      ? (() => {
          const sab = new SharedArrayBuffer(64 + RING_CAPACITY * 8);
          Atomics.store(new Int32Array(sab, 0, 16), 3, RING_CAPACITY);
          return sab;
        })()
      : null;
  const ringHeader = audioRing ? new Int32Array(audioRing, 0, 16) : null;
  // Diagnostics and the benchmark harness read the same ring the worklet does.
  window.__quoinRing = audioRing;


  let sink = () => {};
  let fitHook = () => {};

  let worker = null;
  let paused = false;
  let sessionLoaded = false;
  let imageData = null;
  let canvas = null;
  let stage = null;
  let current = null;

  let audio = null;
  let audioNode = null;
  let gain = null;
  let audioSetup = null;
  let jitActive = false;
  let volume = 0.8;
  let muted = false;

  let autosaveTimer = 0;
  let pendingUpdate = false;
  let savesWaiters = [];
  let savesSeq = 0;
  let saveLoop = null;
  let saveAgain = false;
  let loadGeneration = 0;
  let transitionTail = Promise.resolve();

  // Serialise ownership changes; a newer request cancels preparation, never the live worker's replies.
  function queueTransition(run) {
    const task = transitionTail.catch(() => {}).then(run);
    transitionTail = task;
    return task;
  }

  let holds = new Map();
  let heldListener = null;
  let pointerDown = false;

  function heldSet() {
    return new Set(holds.keys());
  }

  function notifyHeld() {
    if (heldListener) heldListener(heldSet());
  }

  let frameCount = 0;
  let frameWindow = performance.now();
  let framesPerSecond = 0;

  // A/V lock: sound written now is heard after the ring's target depth plus the device's own
  // latency, so a frame produced at the same guest moment is held that long before it is drawn. The
  // queue is capped: a frame older than the ones behind it is superseded, not replayed.
  let syncLock = true;
  // Whether the next pack boots on the translating backend. Read at `load`: the choice applies to a
  // launch, not to a session that is already running.
  let useJit = true;
  let frameQueue = [];
  let frameQueueBytes = 0;
  const FRAME_QUEUE_MAX_FRAMES = 64;
  const FRAME_QUEUE_MAX_BYTES = 64 * 1024 * 1024;
  let frameTimer = 0;

  function audioLatencyMs() {
    if (!audio || !audioNode) return 0;
    const device = ((audio.baseLatency || 0) + (audio.outputLatency || 0)) * 1000;
    let buffered = 0;
    if (ringHeader) {
      const cap = Atomics.load(ringHeader, 3);
      const depth =
        (Atomics.load(ringHeader, 1) - Atomics.load(ringHeader, 0) + cap) % cap;
      buffered = (depth / (audio.sampleRate || 44100)) * 1000;
    }
    // One render quantum is how far the audio thread runs ahead of what is audible.
    return Math.max(0, device + buffered + (128 / (audio.sampleRate || 44100)) * 1000);
  }

  function paint(frame) {
    if (!canvas) return;
    const { pixels, width, height } = frame;
    const ctx = canvas.getContext("2d");
    if (!imageData || canvas.width !== width || canvas.height !== height) {
      canvas.width = width;
      canvas.height = height;
      imageData = ctx.createImageData(width, height);
      fitHook();
    }
    imageData.data.set(new Uint8ClampedArray(pixels));
    ctx.putImageData(imageData, 0, 0);
    const now = performance.now();
    frameCount += 1;
    if (now - frameWindow >= 1000) {
      framesPerSecond = (frameCount * 1000) / (now - frameWindow);
      frameCount = 0;
      frameWindow = now;
    }
  }

  function scheduleFrames() {
    // A timer, not requestAnimationFrame: a hidden or headless page throttles rAF to about 1 Hz,
    // which would starve the picture while the sound keeps playing.
    if (!frameTimer) frameTimer = setTimeout(flushFrames, 5);
  }

  function flushFrames() {
    frameTimer = 0;
    if (frameQueue.length === 0) return;
    const delay = syncLock ? audioLatencyMs() : 0;
    const now = performance.now();
    let due = null;
    while (frameQueue.length && frameQueue[0].at + delay <= now) {
      due = frameQueue.shift();
      frameQueueBytes -= due.bytes;
    }
    if (due) paint(due);
    // Frames are capped by count and by bytes: a high-resolution stream would otherwise let the
    // count cap hold hundreds of megabytes. The caps stay well above the audio lock's delay.
    while (
      frameQueue.length > FRAME_QUEUE_MAX_FRAMES ||
      frameQueueBytes > FRAME_QUEUE_MAX_BYTES
    ) {
      const dropped = frameQueue.shift();
      frameQueueBytes -= dropped.bytes;
    }
    if (frameQueue.length) scheduleFrames();
  }

  function enqueueFrame(pixels, width, height) {
    const bytes = pixels.byteLength || 0;
    frameQueue.push({ pixels, width, height, bytes, at: performance.now() });
    frameQueueBytes += bytes;
    scheduleFrames();
  }

  function emit(event) {
    runtimeLog.record(event.type,event);
    sink(event);
  }

  function clearSurface() {
    if (frameTimer) clearTimeout(frameTimer);
    frameTimer = 0;
    frameQueue.length = 0;
    frameQueueBytes = 0;
    imageData = null;
    if (canvas) canvas.getContext("2d").clearRect(0, 0, canvas.width, canvas.height);
    frameCount = 0;
    framesPerSecond = 0;
    frameWindow = performance.now();
  }

  function setStatus(text) {
    emit({ type: "status", text });
  }

  function setSurface(nextCanvas, nextStage) {
    canvas = nextCanvas;
    stage = nextStage;
  }

  function setFit(hook) {
    fitHook = hook;
  }

  function updateAudioPlayback(reset = false) {
    const active = sessionLoaded && !paused && !!worker;
    if (ringHeader) Atomics.store(ringHeader, 5, active ? 1 : 0);
    audioNode?.port.postMessage({ type: "playback", active, reset });
  }

  const makeWorker = () =>
    new Worker(new URL("worker.js", document.baseURI), { type: "module" });

  // A browser whose audio endpoint is missing or wedged can leave the worklet's module pending
  // forever. The run must not wait on the sound card, so the audio setup gets a bounded wait and a
  // timeout falls back to the silent path.
  function ensureAudio() {
    if (audioNode) return Promise.resolve();
    if (audioSetup) return audioSetup;
    audioSetup = (async () => {
      try {
        if (!audio) {
          audio = new AudioContext({ sampleRate: 44100, latencyHint: "interactive" });
        }
        await withTimeout(
          audio.audioWorklet.addModule(new URL("audio-worklet.js", document.baseURI)),
          3000,
          "audio worklet timed out",
        );
        const node = new AudioWorkletNode(audio, "quoin-audio", {
          processorOptions: { ring: audioRing },
        });
        gain = audio.createGain();
        gain.gain.value = muted ? 0 : volume;
        node.connect(gain).connect(audio.destination);
        if (!audioRing) {
          node.port.onmessage = (event) => {
            const buffered = event.data && event.data.buffered;
            if (typeof buffered === "number" && worker) {
              sendToWorker(worker, { type: "buffered", frames: buffered, consumed: event.data.consumed });
            }
          };
        }
        await withTimeout(audio.resume(), 3000, "audio resume timed out");
        audioNode = node;
        updateAudioPlayback();
      } catch (error) {
        // A silent run is better than no run: the picture does not need the sound card.
        console.warn("quoin: audio unavailable", error);
        audioNode = null;
        // Without a graph, `audio.state` would still claim "running" while no sample is consumed.
        if (audio) {
          try { await audio.close(); } catch {}
          audio = null;
        }
      } finally {
        audioSetup = null;
      }
    })();
    return audioSetup;
  }

  // Browsers may hold an AudioContext suspended until a later gesture (or after an interruption).
  // Retry on the next interaction instead of leaving the whole session silent.
  function unlockAudio() {
    if (audio && audio.state === "suspended") {
      void audio.resume().catch(() => {});
    }
  }

  addEventListener("pointerdown", unlockAudio, { capture: true, passive: true });
  addEventListener("keydown", unlockAudio, { capture: true, passive: true });
  const onVisibility = () => { if (!document.hidden) unlockAudio(); };
  document.addEventListener("visibilitychange", onVisibility);

  function onWorkerMessage(event) {
    const message = event.data;
    if (!isFromWorker(message)) { fail(new Error("protocolMismatch")); return; }
    switch (message.type) {
      case "loaded":
        sessionLoaded = true;
        updateAudioPlayback();
        jitActive = !!message.jit;
        emit({ type: "ready", rate: message.rate });
        break;
      case "frame":
        enqueueFrame(message.pixels, message.width, message.height);
        break;
      case "audio":
        if (audioNode && sessionLoaded) {
          audioNode.port.postMessage(
            { left: message.left, right: message.right },
            [message.left, message.right],
          );
        }
        break;
      case "saves": {
        const waiters = savesWaiters.filter((waiter) => waiter.id === message.id);
        savesWaiters = savesWaiters.filter((waiter) => waiter.id !== message.id);
        for (const waiter of waiters) {
          clearTimeout(waiter.timer);
          waiter.resolve(message.files);
        }
        break;
      }
      case "error":
        fail(new Error(message.message || "worker failed"));
        break;
      case "ended":
        setPaused(true);
        updateAudioPlayback(true);
        clearSurface();
        emit({ type: "exit" });
        break;
      default:
        break;
    }
  }

  function fail(error) {
    const failed = worker;
    worker = null;
    failed?.terminate();
    sessionLoaded = false;
    updateAudioPlayback(true);
    clearSurface();
    jitActive = false;
    releaseSessionLock();
    settleSavesWaiters(error instanceof Error ? error : new Error(String(error)));
    emit({ type: "error", message: error && error.message ? error.message : String(error) });
  }

  function settleSavesWaiters(error) {
    const waiters = savesWaiters;
    savesWaiters = [];
    for (const waiter of waiters) {
      clearTimeout(waiter.timer);
      waiter.reject(error || new Error("saves unavailable"));
    }
  }

  function requestSaves(timeoutMs = 4000) {
    return new Promise((resolve, reject) => {
      if (!worker || !sessionLoaded) {
        resolve([]);
        return;
      }
      const waiter = { id: ++savesSeq, resolve, reject, timer: 0 };
      waiter.timer = setTimeout(() => {
        savesWaiters = savesWaiters.filter((entry) => entry !== waiter);
        reject(new Error("save request timed out"));
      }, timeoutMs);
      savesWaiters.push(waiter);
      try {
        sendToWorker(worker, { type: "saves", id: waiter.id });
      } catch (error) {
        clearTimeout(waiter.timer);
        savesWaiters = savesWaiters.filter((entry) => entry !== waiter);
        reject(error);
      }
    });
  }

  // Saves are serialised through one loop. A second call while the first is in flight marks the
  // loop to fetch one more time and joins it, instead of returning early and letting the caller
  // switch packs or leave the page before the save it asked for has happened. Every request has a
  // timeout and is rejected when its worker dies, so `saveLoop` can never wedge forever.
  function persistNow() {
    if (!sessionLoaded || !current || !worker) return Promise.resolve([]);
    saveAgain = true;
    if (saveLoop) return saveLoop;
    saveLoop = (async () => {
      let files = [];
      try {
        while (saveAgain) {
          saveAgain = false;
          if (!sessionLoaded || !current || !worker) break;
          const key = current.key;
          const latest = await requestSaves();
          await persistSaves(key, latest);
          files = latest;
          emit({ type: "library" });
        }
      } catch (error) {
        if (error && typeof error === "object") error.saveFailure = true;
        emit({ type: "save-error", message: error && error.message ? error.message : String(error) });
        throw error;
      } finally {
        saveLoop = null;
      }
      return files;
    })();
    return saveLoop;
  }

  function saveDetailsOf(key) {
    return queueTransition(async () => {
      const files = await completeSaveEntries(key);
      const entry = await store("saves", "readonly", (s) => s.get(key));
      return { updated: entry?.updated || null, files: files.map(([name, data]) => ({ name, bytes: data.byteLength })) };
    });
  }

  async function prepareSaveLayout(meta, files) {
    if (meta.saveLayout === 1 || !library.commitSaveLayout) return meta;
    const source = files || await readPackCache(meta.dirName || cacheDirName(meta.key));
    const updated = await library.commitSaveLayout(meta, source);
    return { ...updated, ...meta, saveLayout: updated.saveLayout, savePaths: updated.savePaths };
  }

  async function completeSaveEntries(key) {
    const meta = await store("packs", "readonly", (s) => s.get(key));
    if (meta && meta.saveLayout !== 1) {
      if (activeLease?.key === key) await prepareSaveLayout(meta);
      else {
        const lease = await acquireSessionLock(key);
        try { await prepareSaveLayout(meta); } finally { lease.release(); }
      }
    }
    const entry = await store("saves", "readonly", (s) => s.get(key));
    return entry?.files || [];
  }

  function downloadSavesOf(key, module) {
    // Serialize with switches: the selected installation must own the final snapshot we export.
    return queueTransition(async () => {
      if (current?.key === key && sessionLoaded) await persistNow();
      const files = await completeSaveEntries(key);
      if (!files.length) throw new Error("nothingSaved");
      const entries = files.map(([name, data]) => [name, new Uint8Array(data)]);
      const stem = module.replace(/\.[^.]+$/, "");
      download(makeZip(entries), `quoin-saves-${stem}.zip`);
      return true;
    });
  }

  function backupSavesOf(metas) {
    return queueTransition(async () => {
      if (sessionLoaded && metas.some((meta) => meta.key === current?.key)) await persistNow();
      const entries = [];
      const manifest = { format: "quoin-save-backup", version: 1, applications: [] };
      let total = 0;
      for (const [index, meta] of metas.entries()) {
        const files = await completeSaveEntries(meta.key);
        if (!files.length) continue;
        total += files.reduce((sum, [, bytes]) => sum + bytes.byteLength, 0);
        if (total > 128 * 1024 * 1024) throw new Error("tooBig");
        const name = `${index + 1}-${meta.installId || "legacy"}.zip`;
        entries.push([name, new Uint8Array(await makeZip(files).arrayBuffer())]);
        manifest.applications.push({ key: meta.key, module: meta.module, sourcePath: meta.sourcePath || meta.dir, archive: name });
      }
      if (!entries.length) throw new Error("nothingSaved");
      entries.push(["manifest.json", new TextEncoder().encode(JSON.stringify(manifest, null, 2))]);
      download(makeZip(entries), "quoin-save-backup.zip");
      return entries.length - 1;
    });
  }

  async function exportCurrentSaves() {
    if (!current || !sessionLoaded) throw new Error("workerFailed");
    const module = current.module;
    const files = await requestSaves();
    if (!files.length) throw new Error("nothingSaved");
    download(makeZip(files), `quoin-saves-${module.replace(/\.[^.]+$/, "")}.zip`);
  }

  // A candidate lease coexists with the current lease until saving and preparation succeed.
  let activeLease = null;

  function releaseSessionLock() {
    const lease = activeLease;
    activeLease = null;
    lease?.release();
  }

  function acquireSessionLock(key) {
    if (activeLease?.key === key) return Promise.resolve(activeLease);
    if (!navigator.locks || typeof navigator.locks.request !== "function") {
      return Promise.resolve({ key, release() {} });
    }
    return new Promise((resolve, reject) => {
      navigator.locks.request(`quoin-play:${key}`, { ifAvailable: true }, async (lock) => {
        if (!lock) throw new Error("alreadyRunning");
        await new Promise((release) => resolve({ key, release }));
      }).catch(reject);
    });
  }

  async function mutatePack(key, run) {
    if (disposed) throw new Error("engineDisposed");
    if (activeLease?.key === key) throw new Error("alreadyRunning");
    const lease = await acquireSessionLock(key);
    try { return await run(); }
    finally { lease.release(); }
  }

  function saveInBackground() {
    // persistNow reports recoverable errors without changing the live session's ready state.
    void persistNow().catch(() => {});
  }

  function startPack(pack, fontMode = "unicode") {
    if (disposed) return Promise.reject(new Error("engineDisposed"));
    if (pendingUpdate) return Promise.reject(new Error("updateRequired"));
    const generation = ++loadGeneration;
    const audioReady = ensureAudio();
    return queueTransition(() => switchPack(pack, generation, audioReady, fontMode));
  }

  async function switchPack(pack, generation, audioReady, fontMode) {
    if (generation !== loadGeneration) return;
    const key = keyOf(pack);
    let lease = null;
    let nextWorker = null;
    const previousWorker = worker;
    const wasPaused = paused;
    try {
      let dirName = pack.dirName;
      if (!pack.cached) {
        const existing = await store("packs", "readonly", (s) => s.get(key));
        if (existing && !pack.replaceExisting) throw new Error("packExists");
        if (generation !== loadGeneration) return;
        dirName = pack.stagedDirName || await cachePack(key, pack.files);
        if (generation !== loadGeneration) return;
      }
      if (generation !== loadGeneration) return;
      if (!dirName) dirName = cacheDirName(key);
      let files = pack.files;
      if (!files) {
        try {
          files = await readPackCache(dirName, (done) => {
            if (generation === loadGeneration) setStatus(T("import.restoring", { done }));
          });
        } catch (error) {
          throw new Error("cacheMissing", { cause: error });
        }
      }
      if (generation !== loadGeneration) return;
      if (!files?.length) throw new Error("cacheEmpty");
      if (!files.some(([name]) => String(name).toLowerCase() === String(pack.module).toLowerCase())) {
        throw new Error("cacheNoModule");
      }
      await audioReady;
      const fonts = await allFonts();
      if (generation !== loadGeneration) return;
      lease = await acquireSessionLock(key);
      if (generation !== loadGeneration) return;
      // Freeze the old guest before its last snapshot, but retain it if saving fails.
      if (sessionLoaded) {
        releaseAll();
        setPaused(true);
      }
      await persistNow();
      if (generation !== loadGeneration) return;
      if (pack.cached) {
        pack = await prepareSaveLayout({ ...pack, key }, files);
        const savePaths = new Set(pack.savePaths || []);
        files = files.filter(([name]) => !savePaths.has(name));
      }
      // The snapshot belongs inside the lease, after our own last write when restarting a pack.
      const saved = await loadSaved(key);
      if (generation !== loadGeneration) return;
      if (!pack.cached) {
        // Another tab may have installed this name while preparation was in progress.
        const existing = await store("packs", "readonly", (s) => s.get(key));
        if (existing && !pack.replaceExisting) throw new Error("packExists");
        if (generation !== loadGeneration) return;
        await store("packs", "readwrite", (s) => s.put({
          key, dirName, dir: pack.dir, module: pack.module,
          width: pack.width, height: pack.height, updated: Date.now(),
        }));
        announceChange();
      }
      if (generation !== loadGeneration) return;
      nextWorker = makeWorker();
      nextWorker.onmessage = (event) => {
        if (worker !== nextWorker) return;
        onWorkerMessage(event);
      };
      nextWorker.onerror = (event) => {
        if (worker !== nextWorker) return;
        fail(event.message || "worker failed");
      };
      const fontPairs = fonts.map((entry) => [entry.slot, entry.bytes]);
      const transfer = [];
      for (const [, bytes] of [...files, ...saved, ...fontPairs]) {
        if (bytes?.buffer instanceof ArrayBuffer && !transfer.includes(bytes.buffer)) transfer.push(bytes.buffer);
      }
      sendToWorker(nextWorker, {
        type: "load", dir: pack.dir, module: pack.module, width: pack.width, height: pack.height,
        files, saves: saved, ring: audioRing, jit: useJit, fonts: fontPairs,
        platform: pack.platform || "auto", carrier: pack.carrier || "auto", fontMode,
      }, transfer);
      // No await in the ownership handoff: callbacks can only observe a complete new session.
      settleSavesWaiters(new Error("session replaced"));
      previousWorker?.terminate();
      worker = nextWorker;
      if (activeLease !== lease) releaseSessionLock();
      activeLease = lease;
      current = { key, dirName, dir: pack.dir, module: pack.module, width: pack.width, height: pack.height };
      sessionLoaded = false;
      updateAudioPlayback(true);
      jitActive = false;
      paused = false;
      pointerDown = false;
      clearSurface();
      setStatus("status.starting");
      runtimeLog.record('session-start');
      if (!autosaveTimer) autosaveTimer = setInterval(saveInBackground, 4000);
      emit({ type: "library" });
    } finally {
      if (nextWorker && worker !== nextWorker) nextWorker.terminate();
      if (lease && activeLease !== lease) lease.release();
      if (worker === previousWorker && worker && sessionLoaded) setPaused(wasPaused);
    }
  }

  function loadCached(meta, fontMode = "unicode") {
    // Enter the generation gate before OPFS reads, so leaving cancels even a slow restoration.
    return startPack({ ...meta, cached: true }, fontMode);
  }

  function leavePack() {
    const generation = ++loadGeneration;
    return queueTransition(async () => {
      if (generation !== loadGeneration) return false;
      const wasPaused = paused;
      const previousWorker = worker;
      try {
        if (sessionLoaded) { releaseAll(); setPaused(true); }
        await persistNow();
        if (generation !== loadGeneration) return false;
        stopPack();
        return true;
      } finally {
        if (worker === previousWorker && worker && sessionLoaded) setPaused(wasPaused);
      }
    });
  }

  async function listPacks() {
    const [packs, saves] = await Promise.all([allPacks(), allSaves()]);
    const byKey = new Map(saves.map((entry) => [entry.key, entry]));
    return packs
      .sort((a, b) => (b.updated || 0) - (a.updated || 0))
      .map((meta) => {
        const save = byKey.get(meta.key);
        const bytes = save && save.files
          ? save.files.reduce((sum, [, data]) => sum + data.length, 0)
          : 0;
        return { ...meta, saveBytes: bytes, saveUpdated: save ? save.updated : null };
      });
  }

  function releaseAll() {
    for (const [code, entry] of Array.from(holds.entries())) {
      holds.delete(code);
      if (sessionLoaded && worker) {
        sendToWorker(worker, { type: "release", code, modifiers: entry.modifiers });
      }
    }
    notifyHeld();
  }

  /** Hold the guest where it stands. The worker stops stepping and stops producing audio; the page
   *  keeps its canvas, the pack keeps its memory, and a resume continues from the same turn. */
  function setPaused(on) {
    if (on) releaseAll();
    paused = !!on;
    updateAudioPlayback();
    if (worker) sendToWorker(worker, { type: "pause", paused });
  }

  /** End the running session and go back to nothing loaded. Saves are the caller's job to persist
   *  first; this only tears down the worker and the page-side bookkeeping. */
  function stopPack() {
    loadGeneration += 1;
    releaseSessionLock();
    releaseAll();
    settleSavesWaiters(new Error("session stopped"));
    if (worker) {
      worker.terminate();
      worker = null;
    }
    if (autosaveTimer) {
      clearInterval(autosaveTimer);
      autosaveTimer = 0;
    }
    sessionLoaded = false;
    updateAudioPlayback(true);
    jitActive = false;
    paused = false;
    current = null;
    clearSurface();
    pointerDown = false;
  }

  function press(code, modifiers = 0) {
    if (!sessionLoaded || !worker || paused) return;
    const entry = holds.get(code) || { count: 0, modifiers };
    if (entry.count === 0) entry.modifiers = modifiers;
    entry.count += 1;
    holds.set(code, entry);
    if (entry.count === 1) {
      sendToWorker(worker, { type: "press", code, modifiers: entry.modifiers });
    }
    notifyHeld();
  }

  function release(code, modifiers) {
    const entry = holds.get(code);
    if (!entry || entry.count === 0) return;
    if (entry.count === 1) {
      holds.delete(code);
      if (sessionLoaded && worker) {
        sendToWorker(worker, {
          type: "release",
          code,
          modifiers: modifiers == null ? entry.modifiers : modifiers,
        });
      }
    } else {
      entry.count -= 1;
    }
    notifyHeld();
  }

  function repeat(code, modifiers = 0) {
    if (sessionLoaded && worker && !paused) {
      sendToWorker(worker, { type: "repeat", code, modifiers });
    }
  }

  function event(evt, wp, dwp) {
    if (sessionLoaded && worker && !paused) {
      sendToWorker(worker, { type: "event", evt, wp, dwp });
    }
  }

  function pointer(event, x, y) {
    if (sessionLoaded && worker && !paused) {
      sendToWorker(worker, { type: "pointer", event, x, y });
    }
  }

  window.__quoinAv = () => ({
    delay: syncLock ? audioLatencyMs() : 0,
    queue: frameQueue.length,
    base: audio ? audio.baseLatency : null,
    output: audio ? audio.outputLatency : null,
    state: audio ? audio.state : null,
  });

  function setVolume(next) {
    volume = next;
    if (gain) gain.gain.value = muted ? 0 : volume;
  }

  function setMuted(next) {
    muted = next;
    if (gain) gain.gain.value = muted ? 0 : volume;
  }

  function stats() {
    const capacity = ringHeader ? Atomics.load(ringHeader, 3) : 0;
    const depth = ringHeader
      ? (Atomics.load(ringHeader, 1) - Atomics.load(ringHeader, 0) + capacity) % capacity
      : null;
    const underruns = ringHeader ? Atomics.load(ringHeader, 2) : null;
    return {
      fps: framesPerSecond,
      depth,
      depthMs: depth === null ? null : (depth / 44100) * 1000,
      underruns,
      latency: syncLock ? audioLatencyMs() : 0,
      isolated: self.crossOriginIsolated,
      audio: audio ? audio.state : "unavailable",
      size: canvas ? [canvas.width, canvas.height] : null,
      jit: jitActive,
    };
  }

  function setPointerDown(next) {
    pointerDown = next;
  }

  const engine = {
    listen(fn) {
      sink = fn;
    },
    setSurface,
    setFit,
    startPack,
    loadCached,
    listPacks,
    persistNow,
    requestSaves,
    downloadSavesOf,
    backupSavesOf,
    saveDetailsOf,
    exportCurrentSaves,
    forgetPack,
    deleteSaves,
    mutatePack,
    isRunning: () => sessionLoaded,
    current: () => current,
    press,
    release,
    releaseAll,
    repeat,
    event,
    pointer,
    setVolume,
    setMuted,
    setSyncLock: (on) => {
      syncLock = on;
    },
    setJit: (on) => {
      useJit = !!on;
    },
    setPaused,
    stopPack,
    leavePack,
    saveInBackground,
    setPointerDown,
    getPointerDown: () => pointerDown,
    onHeld(fn) {
      heldListener = fn;
      fn(heldSet());
      return () => {
        if (heldListener === fn) heldListener = null;
      };
    },
    updateReady: () => pendingUpdate,
    noteUpdate() { pendingUpdate = true; emit({ type: "update" }); },
    dispose() {
      if (disposed) return;
      disposed = true;
      stopPack();
      if (frameTimer) clearTimeout(frameTimer);
      frameTimer = 0;
      addEventListenerHost.removeEventListener?.("pointerdown", unlockAudio, true);
      addEventListenerHost.removeEventListener?.("keydown", unlockAudio, true);
      document.removeEventListener?.("visibilitychange", onVisibility);
      audioNode?.disconnect?.();
      audioNode?.port.close?.();
      gain?.disconnect?.();
      void audio?.close().catch(() => {});
    },
    stats,
  };


  return engine;
}
