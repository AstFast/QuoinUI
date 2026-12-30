import assert from "node:assert/strict";
import test from "node:test";
import { sendToWorker, isFromWorker, BUILD, PROTOCOL } from "../public/protocol.js";

import { createEngine } from "../src/engine/session.js";
import { readZip } from "../src/storage/save-archive.js";
import { mergeInitialSaves, isInitialSave } from "../src/storage/save-baseline.js";

const tick = () => new Promise((resolve) => setImmediate(resolve));
const pack = (name) => ({ dir: name, module: "app.mod", width: 240, height: 320, cached: true, dirName: name, files: [["app.mod", new Uint8Array([1])]] });

function host() {
  const held = new Set();
  const workers = [];
  const writes = [];
  const events = [];
  const metadata = new Map();
  const saves = new Map();
  const downloads = [];
  let replySaves = true;
  let rejectWrite = false;
  let cacheReader = async () => [["app.mod", new Uint8Array([1])]];
  const locks = { request: async (name, options, run) => {
    if (held.has(name)) return run(null);
    held.add(name);
    try { return await run({ name }); } finally { held.delete(name); }
  } };
  class Worker {
    constructor() { this.terminated = false; this.messages = []; workers.push(this); }
    postMessage(message) {
      this.messages.push(message);
      if (message.type === "load") queueMicrotask(() => this.onmessage?.({ data: { protocol: PROTOCOL, build: BUILD, type: "loaded", rate: 44100 } }));
      if (replySaves && message.type === "saves") queueMicrotask(() => this.onmessage?.({ data: { protocol: PROTOCOL, build: BUILD, type: "saves", id: message.id, files: [["save.dat", new Uint8Array([42])]] } }));
    }
    terminate() { this.terminated = true; }
  }
  const context = {
    console, sendToWorker, BUILD, PROTOCOL, window: {}, Worker, URL, Uint8Array, ArrayBuffer, Promise, Error, Map, Set, Atomics,
    performance, navigator: { locks }, document: { baseURI: "https://quoin.test/", addEventListener() {} },
    addEventListener() {}, setTimeout: (fn, ms) => setTimeout(fn, Math.min(ms, 50)), clearTimeout,
    setInterval: () => 1, clearInterval() {}, audioRing: null, ringHeader: null,
    T: (key) => key, keyOf: (p) => `${p.dir}/${p.module}`, isFromWorker,
    announceChange() {}, store: async (name, mode, run) => {
      const records = name === "saves" ? saves : metadata;
      const request = run({ get: (key) => ({ result: records.get(key) }), put: (entry) => { records.set(entry.key, entry); return { result: entry.key }; } });
      return request?.result;
    }, cacheDirName: (key) => key,
    allFonts: async () => [], readPackCache: (...args) => cacheReader(...args),
    loadSaved: async (key) => { events.push(["read", key, held.has(`quoin-play:${key}`)]); return saves.get(key)?.files || []; },
    commitSaveLayout: async (meta, source) => {
      const previous=metadata.get(meta.key);
      if(previous?.saveLayout===1) return previous;
      const updated={...meta,saveLayout:1,savePaths:source.filter(([name])=>isInitialSave(name)).map(([name])=>name)};
      metadata.set(meta.key,updated);
      saves.set(meta.key,{key:meta.key,files:mergeInitialSaves(source,saves.get(meta.key)?.files||[]),updated:7});
      return updated;
    },
    persistSaves: async (key, files) => { if (rejectWrite) throw new Error("disk full"); writes.push({ key, files }); saves.set(key,{key,files,updated:Date.now()}); },
    forgetPack() {}, deleteSaves() {},
    AudioContext: class {
      constructor() { this.audioWorklet = { addModule: async () => {} }; this.state = "running"; this.sampleRate = 44100; }
      createGain() { return { gain: {}, connect() {}, disconnect() {} }; }
      async resume() {}
      async close() {}
    },
    AudioWorkletNode: class { constructor() { this.port = { postMessage(message) { events.push({type:"audio-playback", ...message}); } }; } connect(gain) { return gain; } disconnect() {} },
  };
  context.api = createEngine({ library: context, translate: context.T, download(blob,name) { downloads.push({blob,name}); } }, context);
  context.api.listen((e) => events.push(e));
  return { ...context, api: context.api, held, workers, writes, events, metadata, saves, downloads,
    blockSaveReplies: () => { replySaves = false; },
    rejectWrites: () => { rejectWrite = true; },
    readCache: (fn) => { cacheReader = fn; },
    async close() { context.api.dispose(); await tick(); },
  };
}

test("switching persists the old worker before terminating it", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    await h.api.startPack(pack("B"));
    assert.equal(h.writes.at(-1)?.key, "A/app.mod");
    assert.equal(h.workers[0].terminated, true);
    assert.equal(h.api.current().key, "B/app.mod");
  } finally { await h.close(); }
});

test("leaving clears the displayed frame and cancels delayed frames", async () => {
  const h = host();
  const calls = [];
  const ctx = { clearRect(...args) { calls.push(["clear", ...args]); }, createImageData(w,h) { return {data:new Uint8ClampedArray(w*h*4)}; }, putImageData() { calls.push(["paint"]); } };
  h.api.setSurface({width:2,height:2,getContext:()=>ctx}, null);
  try {
    await h.api.startPack(pack("A"));
    const worker = h.workers[0];
    worker.onmessage({data:{protocol:PROTOCOL,build:BUILD,type:"frame",width:2,height:2,generation:1,pixels:new ArrayBuffer(16)}});
    await h.api.leavePack();
    const paints = calls.filter(c=>c[0]==="paint").length;
    await new Promise(resolve=>setTimeout(resolve,20));
    assert.equal(calls.filter(c=>c[0]==="paint").length,paints);
    assert.deepEqual(calls.at(-1),["clear",0,0,2,2]);
    assert.equal(h.api.current(),null);
    assert.equal(worker.terminated,true);
  } finally { await h.close(); }
});

test("a guest exit clears the surface and retains final saves until leaving", async () => {
  const h=host();let clears=0;
  h.api.setSurface({width:2,height:2,getContext:()=>({clearRect(){clears++;}})},null);
  try {
    await h.api.startPack(pack("A"));
    h.workers[0].onmessage({data:{protocol:PROTOCOL,build:BUILD,type:"ended"}});
    assert.ok(h.events.some(e=>e.type==="exit"));
    assert.ok(clears>=2);
    assert.equal(h.workers[0].terminated,false);
    await h.api.leavePack();
    assert.equal(h.writes.at(-1).key,"A/app.mod");
    assert.equal(h.workers[0].terminated,true);
  } finally {await h.close();}
});

test("save export refreshes the active installation instead of downloading an old test file",async()=>{
  const h=host();
  try {
    h.saves.set("A/app.mod",{files:[["test.dat",new Uint8Array([1,2,3,4])]]});
    await h.api.startPack(pack("A"));
    await h.api.downloadSavesOf("A/app.mod","app.mod");
    const files=await readZip(new Uint8Array(await h.downloads[0].blob.arrayBuffer()));
    assert.deepEqual(files,[["save.dat",new Uint8Array([42])]]);
    assert.equal(h.writes.at(-1).key,"A/app.mod");
    assert.deepEqual((await h.api.saveDetailsOf("A/app.mod")).files,[{name:"save.dat",bytes:1}]);
  } finally {await h.close();}
});

test("exporting another version preserves its exact filenames and byte slices",async()=>{
  const h=host();
  try {
    const bytes=new Uint8Array([9,1,2,3,9]).subarray(1,4);
    h.saves.set("A/app.mod@other",{files:[["s0.save",bytes],["folder/s1.save",new Uint8Array(0)]],updated:7});
    await h.api.startPack(pack("A"));
    await h.api.downloadSavesOf("A/app.mod@other","app.mod");
    assert.equal(h.writes.length,0);
    assert.deepEqual(await readZip(new Uint8Array(await h.downloads[0].blob.arrayBuffer())),[["s0.save",new Uint8Array([1,2,3])],["folder/s1.save",new Uint8Array(0)]]);
    assert.deepEqual(await h.api.saveDetailsOf("A/app.mod@other"),{updated:7,files:[{name:"s0.save",bytes:3},{name:"folder/s1.save",bytes:0}]});
  } finally {await h.close();}
});

test("a failed final save prevents exporting a stale snapshot",async()=>{
  const h=host();
  try {
    await h.api.startPack(pack("A"));
    h.rejectWrites();
    await assert.rejects(h.api.downloadSavesOf("A/app.mod","app.mod"),/disk full/);
    assert.equal(h.downloads.length,0);
  } finally {await h.close();}
});

test("legacy export includes unchanged initial saves and latest overlay, without running a guest",async()=>{
  const h=host();
  try {
    h.metadata.set("A/app.mod",{...pack("A"),key:"A/app.mod"});
    h.readCache(async()=>[["app.mod",new Uint8Array(10)],["s0.save",new Uint8Array(8164)],["s1.save",new Uint8Array([1])],["texture.dat",new Uint8Array(30)]]);
    h.saves.set("A/app.mod",{files:[["s1.save",new Uint8Array([9,8])],["test.dat",new Uint8Array(4)]]});
    await h.api.downloadSavesOf("A/app.mod","app.mod");
    const files=await readZip(new Uint8Array(await h.downloads[0].blob.arrayBuffer()));
    assert.deepEqual(files.map(([name,data])=>[name,data.length]),[["s0.save",8164],["s1.save",2],["test.dat",4]]);
    assert.equal(h.workers.length,0);
  } finally {await h.close();}
});

test("initial progress is restored as writable saves and never resurrects after deletion",async()=>{
  const h=host();
  const files=[["app.mod",new Uint8Array(1)],["s0.save",new Uint8Array([3])]];
  const meta={...pack("A"),key:"A/app.mod",files};
  try {
    h.metadata.set(meta.key,meta);
    await h.api.startPack(meta);
    const first=h.workers[0].messages.find(message=>message.type==="load");
    assert.deepEqual(first.files.map(([name])=>name),["app.mod"]);
    assert.deepEqual(first.saves.map(([name])=>name),["s0.save"]);
    await h.api.leavePack();
    h.saves.set(meta.key,{files:[],updated:9});
    await h.api.startPack(h.metadata.get(meta.key));
    const second=h.workers.at(-1).messages.find(message=>message.type==="load");
    assert.deepEqual(second.files.map(([name])=>name),["app.mod"]);
    assert.deepEqual(second.saves,[]);
  } finally {await h.close();}
});

test("bulk backup keeps equal module names in separate, individually importable ZIPs",async()=>{
  const h=host();
  try {
    const metas=[{key:"A@1",module:"same.mod",installId:"one",saveLayout:1},{key:"A@2",module:"same.mod",installId:"two",saveLayout:1}];
    for(const [index,meta] of metas.entries()){h.metadata.set(meta.key,meta);h.saves.set(meta.key,{files:[["s0.save",new Uint8Array([index])]]});}
    assert.equal(await h.api.backupSavesOf(metas),2);
    const outer=await readZip(new Uint8Array(await h.downloads[0].blob.arrayBuffer()));
    const manifest=JSON.parse(new TextDecoder().decode(outer.find(([name])=>name==="manifest.json")[1]));
    for(const [index,item] of manifest.applications.entries()){
      const inner=await readZip(outer.find(([name])=>name===item.archive)[1]);
      assert.equal(inner[0][1][0],index);
    }
  } finally {await h.close();}
});

test("same-name installations retain independent session identities, locks and save destinations", async()=>{
  const h=host();
  try {
    await h.api.loadCached({...pack("same"),key:"same/app.mod@v1"});
    assert.equal(h.api.current().key,"same/app.mod@v1");
    assert(h.held.has("quoin-play:same/app.mod@v1"));
    await h.api.loadCached({...pack("same"),key:"same/app.mod@v2"});
    assert.equal(h.writes.at(-1).key,"same/app.mod@v1");
    assert.equal(h.api.current().key,"same/app.mod@v2");
    assert(h.held.has("quoin-play:same/app.mod@v2"));
    await h.api.leavePack();
    assert.equal(h.writes.at(-1).key,"same/app.mod@v2");
  } finally {await h.close();}
});

test("audio playback follows loaded, paused, resumed and stopped sessions", async()=>{
  const h=host();
  const last=()=>h.events.filter(event=>event.type==="playback").at(-1);
  try {
    await h.api.startPack(pack("A")); await tick();
    assert.equal(last().active,true);
    h.api.setPaused(true); assert.equal(last().active,false);
    h.api.setPaused(false); assert.equal(last().active,true);
    await h.api.leavePack(); assert.equal(last().active,false); assert.equal(last().reset,true);
  } finally {await h.close();}
});

test("a failed save rejects the switch and preserves the current worker and lock", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    h.rejectWrites();
    await assert.rejects(h.api.startPack(pack("B")), /disk full/);
    assert.equal(h.workers[0].terminated, false);
    assert.equal(h.api.current().key, "A/app.mod");
    assert(h.held.has("quoin-play:A/app.mod"));
    await tick();
    assert(!h.held.has("quoin-play:B/app.mod"));
  } finally { await h.close(); }
});

test("a busy target does not release the running pack's lock", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    h.held.add("quoin-play:B/app.mod");
    await assert.rejects(h.api.startPack(pack("B")), /alreadyRunning/);
    await tick();
    assert(h.held.has("quoin-play:A/app.mod"));
    assert.equal(h.workers[0].terminated, false);
    assert.equal(h.api.isRunning(), true);
  } finally { await h.close(); }
});

test("save snapshots are read only while holding the matching pack lock", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    assert(h.events.filter(Array.isArray).every((e) => e[2]));
  } finally { await h.close(); }
});

test("leaving while OPFS is pending cannot start a worker afterwards", async () => {
  const h = host();
  let finishRead;
  h.readCache(() => new Promise((resolve) => { finishRead = resolve; }));
  try {
    const { files, ...meta } = pack("A");
    const loading = h.api.loadCached(meta);
    await tick();
    const leaving = h.api.leavePack();
    finishRead([["app.mod", new Uint8Array([1])]]);
    await Promise.all([loading, leaving]);
    assert.equal(h.workers.length, 0);
    assert.equal(h.api.current(), null);
  } finally { await h.close(); }
});

test("leaving after a storage failure retains the live session", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    h.rejectWrites();
    await assert.rejects(h.api.leavePack(), /disk full/);
    assert.equal(h.workers[0].terminated, false);
    assert(h.held.has("quoin-play:A/app.mod"));
  } finally { await h.close(); }
});

test("a failed switch leaves the old worker able to answer subsequent save requests", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    h.held.add("quoin-play:B/app.mod");
    await assert.rejects(h.api.startPack(pack("B")), /alreadyRunning/);
    const files = await h.api.requestSaves();
    assert.equal(files[0][0], "save.dat");
    await h.api.persistNow();
    assert.equal(h.writes.at(-1).key, "A/app.mod");
  } finally { await h.close(); }
});

test("restarting a pack reads the snapshot after its final save", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    const before = h.writes.length;
    await h.api.startPack(pack("A"));
    assert.equal(h.writes.length, before + 1);
    assert.equal(h.events.filter(Array.isArray).length, 2);
    assert(h.held.has("quoin-play:A/app.mod"));
  } finally { await h.close(); }
});

test("late save responses cannot satisfy a newer request", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    h.blockSaveReplies();
    await assert.rejects(h.api.requestSaves(1), /timed out/);
    const oldId = h.workers[0].messages.at(-1).id;
    const pending = h.api.requestSaves(50);
    const newId = h.workers[0].messages.at(-1).id;
    let resolved = false;
    pending.then(() => { resolved = true; });
    const reply = (id) => ({ data: { protocol: PROTOCOL, build: BUILD, type: "saves", id, files: [] } });
    h.workers[0].onmessage(reply(oldId));
    await tick();
    assert.equal(resolved, false);
    h.workers[0].onmessage(reply(newId));
    await pending;
  } finally { await h.close(); }
});

test("a superseded cached start cannot replace the latest selection", async () => {
  const h = host();
  let finishRead;
  h.readCache(() => new Promise((resolve) => { finishRead = resolve; }));
  try {
    const { files, ...meta } = pack("A");
    const first = h.api.loadCached(meta);
    await tick();
    const latest = h.api.startPack(pack("B"));
    finishRead([["app.mod", new Uint8Array([1])]]);
    await Promise.all([first, latest]);
    assert.equal(h.workers.length, 1);
    assert.equal(h.api.current().key, "B/app.mod");
  } finally { await h.close(); }
});

test("unconfirmed same-name imports do not replace installation metadata", async () => {
  const h = host();
  const old = { key: "A/app.mod", dirName: "old" };
  h.metadata.set(old.key, old);
  try {
    await assert.rejects(h.api.startPack({ ...pack("A"), cached: false, stagedDirName: "new" }), /packExists/);
    assert.equal(h.metadata.get(old.key), old);
    assert.equal(h.workers.length, 0);
  } finally { await h.close(); }
});

test("storage failure cannot commit replacement package metadata", async () => {
  const h = host();
  try {
    await h.api.startPack(pack("A"));
    h.rejectWrites();
    await assert.rejects(h.api.startPack({ ...pack("B"), cached: false, stagedDirName: "new" }), /disk full/);
    assert.equal(h.metadata.has("B/app.mod"), false);
  } finally { await h.close(); }
});

test("save mutations refuse a pack owned by another tab", async () => {
  const h = host();
  let changed = false;
  h.held.add("quoin-play:A/app.mod");
  try {
    await assert.rejects(h.api.mutatePack("A/app.mod", () => { changed = true; }), /alreadyRunning/);
    assert.equal(changed, false);
  } finally { await h.close(); }
});

test("disposing a host cancels pending restoration and prevents reuse", async () => {
  const h = host();
  let finishRead;
  h.readCache(() => new Promise((resolve) => { finishRead = resolve; }));
  const { files, ...meta } = pack("A");
  const starting = h.api.loadCached(meta);
  await tick();
  h.api.dispose();
  finishRead([["app.mod", new Uint8Array([1])]]);
  await starting;
  assert.equal(h.workers.length, 0);
  await assert.rejects(h.api.startPack(pack("B")), /engineDisposed/);
  await assert.rejects(h.api.mutatePack("A/app.mod", () => assert.fail("must not write")), /engineDisposed/);
});


test("keyboard, touch and gamepad aliases keep the last guest owner pressed",async()=>{
 const h=host();try{
  await h.api.startPack(pack("input"));const w=h.workers[0];w.messages.length=0;
  h.api.press(0xe035);h.api.press(0xe035);h.api.press(0xe035);
  assert.equal(w.messages.filter(m=>m.type==="press").length,1);
  h.api.release(0xe035);h.api.release(0xe035);
  assert.equal(w.messages.filter(m=>m.type==="release").length,0);
  h.api.release(0xe035);h.api.release(0xe035);
  assert.equal(w.messages.filter(m=>m.type==="release").length,1);
  for(let i=0;i<100;i++){h.api.press(0xe023);h.api.release(0xe023);}
  const taps=w.messages.filter(m=>m.code===0xe023);assert.equal(taps.length,200);
  for(let i=0;i<taps.length;i++)assert.equal(taps[i].type,i%2?"release":"press");
 }finally{await h.close();}
});

test("engine pause itself releases holds and refuses new input until resume",async()=>{
 const h=host();try{await h.api.startPack(pack("pause-input"));const w=h.workers[0];w.messages.length=0;
 h.api.press(42);h.api.setPaused(true);h.api.press(43);h.api.repeat(43);
 assert.deepEqual(w.messages.map(m=>m.type),["press","release","pause"]);
 h.api.setPaused(false);h.api.press(43);h.api.release(43);
 assert.deepEqual(w.messages.slice(-3).map(m=>m.type),["pause","press","release"]);
 }finally{await h.close();}
});
