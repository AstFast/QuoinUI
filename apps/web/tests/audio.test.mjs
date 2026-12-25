import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import test from "node:test";
import { AudioBufferBudget } from "../public/audio-buffer.js";

const source = readFileSync(new URL("../public/worker.js", import.meta.url), "utf8");
const refill = source.slice(source.indexOf("const produceRing ="), source.indexOf("// The samples are written"));

function worklet(ring = null) {
  let Processor;
  const context = vm.createContext({ Atomics, Int32Array, Float32Array, sampleRate:44100,
    AudioWorkletProcessor:class { constructor() { this.port={postMessage(){}}; } },
    registerProcessor(_name, constructor) { Processor=constructor; },
  });
  vm.runInContext(readFileSync(new URL("../public/audio-worklet.js", import.meta.url),"utf8"),context);
  const processor = new Processor({processorOptions:{ring}});
  const output=[new Float32Array(128),new Float32Array(128)];
  return {processor, output, render(){processor.process([], [output]);}};
}

test("idle, startup, paused and stopped audio do not consume samples or count missing frames",()=>{
  const ring=new SharedArrayBuffer(64+512*8);
  const header=new Int32Array(ring,0,16); header[3]=512;
  const h=worklet(ring);
  for(let i=0;i<10;i++) h.render();
  assert.equal(header[2],0);
  header[5]=1; h.render(); // Waiting for the initial prefill.
  assert.equal(header[2],0);
  header[1]=128; new Float32Array(ring,64,512).fill(.5);
  h.render(); assert.equal(header[0],128); assert.equal(h.output[0][0],.5);
  h.render(); assert.equal(header[2],128); // Real starvation is still measured.
  header[5]=0; header[1]=256;
  for(let i=0;i<10;i++) h.render();
  assert.equal(header[2],128); assert.equal(header[0],128);
  assert.ok(h.output.every(channel=>channel.every(value=>value===0)));
  header[5]=1; h.render(); assert.equal(header[0],256);
  assert.equal(header[2],128);
});

test("fallback queue stays silent while paused and clears old audio on session reset",()=>{
  const h=worklet();
  h.processor.port.onmessage({data:{left:new Float32Array(128).fill(.5).buffer,right:new Float32Array(128).fill(.5).buffer}});
  h.render(); assert.equal(h.processor.frames,128); assert.equal(h.output[0][0],0);
  h.processor.port.onmessage({data:{type:"playback",active:true}});
  h.render(); assert.equal(h.processor.frames,0); assert.equal(h.output[0][0],.5);
  h.processor.port.onmessage({data:{left:new Float32Array(128).buffer,right:new Float32Array(128).buffer}});
  h.processor.port.onmessage({data:{type:"playback",active:false,reset:true}});
  assert.equal(h.processor.frames,0);
});
test("ring refills only the deficit, including consumption already reflected in depth", () => {
  const header = new Int32Array(new SharedArrayBuffer(64));
  header[0] = 20; header[1] = 80;
  const requested = [];
  const context = vm.createContext({ Atomics, ring: { header, cap: 16384 }, session: { audioRate: () => 1000 }, audioBudget:new AudioBufferBudget(),
    RING_READ: 0, RING_WRITE: 1, RING_TARGET_MS: 80, sendAudio: (ms) => requested.push(ms) });
  vm.runInContext(refill + "\nproduceRing();", context);
  assert.deepEqual(requested, [20]);
  header[1] = 100;
  vm.runInContext("produceRing();", context);
  assert.deepEqual(requested, [20]);
});

test("buffer budget absorbs observed stalls, stays bounded and returns to low latency after stability",()=>{
  const budget=new AudioBufferBudget();
  assert.equal(budget.observe(16,16),80);
  assert.equal(budget.observe(116,100),132);
  assert.equal(budget.observe(216,100),132);
  assert.equal(budget.observe(300,16,128),152);
  assert.equal(budget.observe(1000,900),240);
  for(let now=1100;now<11000;now+=100) budget.observe(now,16);
  assert.equal(budget.targetMs,240);
  for(let now=12000;now<50000;now+=1000) budget.observe(now,16);
  assert.equal(budget.targetMs,80);
});

function workerHarness(stepCost=0, rate=1000) {
  const cap=16384;
  const shared=new SharedArrayBuffer(64+cap*8);
  const header=new Int32Array(shared,0,16); header[3]=cap; header[5]=1;
  const memory={buffer:new ArrayBuffer(131072)};
  let now=1;
  let deviceCarry=0;
  let mixerCarry=0;
  const advance=(ms)=>{
    now+=ms;
    const total=deviceCarry+ms*rate/1000;
    const needed=Math.floor(total); deviceCarry=total-needed;
    const available=(header[1]-header[0]+cap)%cap;
    const take=Math.min(needed,available);
    header[0]=(header[0]+take)%cap;
    header[2]+=needed-take;
  };
  const messages=[];
  const mixes=[];
  const fake={ended:()=>false,audioRate:()=>rate,mixAudio:ms=>{mixes.push(ms);const total=mixerCarry+ms*rate/1000;const frames=Math.floor(total);mixerCarry=total-frames;return frames;},audioLeftPtr:()=>0,audioRightPtr:()=>65536,step:()=>advance(stepCost),generation:()=>0};
  const context=vm.createContext({Atomics,SharedArrayBuffer,Int32Array,Float32Array,Uint8ClampedArray,AudioBufferBudget,
    self:{postMessage:message=>messages.push(message)}, performance:{now:()=>now},setTimeout:()=>1,clearTimeout(){},
    PROTOCOL:1,BUILD:"test",isToWorker:()=>true, shared, fake, memory,
  });
  vm.runInContext(source.replace(/^import .*;\r?$/gm,"")+"\nwasm={memory}; session=fake; lastGeneration=0; attachRing(shared);",context);
  return {context,header,advance,mixes,messages,run:code=>vm.runInContext(code,context)};
}

test("real worker refill order stabilises repeated 100 ms guest turns instead of starving every tick",()=>{
  const h=workerHarness(100);
  h.run("sendAudio(80); tick();");
  const initial=h.header[2];
  assert.equal(initial,20);
  for(let i=0;i<100;i++) h.run("tick();");
  assert.equal(h.header[2],initial);
  assert.ok(h.header[6]>=132 && h.header[6]<=240);
  assert.ok((h.header[1]-h.header[0]+16384)%16384>0);
  assert.ok(h.mixes.every(ms=>ms<=240));
});

test("steady timer cadence has no audio deficit or growing latency over thousands of callbacks",()=>{
  const h=workerHarness(2);
  h.run("sendAudio(80); tick();");
  for(let i=0;i<4000;i++){h.advance(14);h.run("tick();");}
  assert.equal(h.header[2],0);
  assert.equal(h.header[6],80);
  const depth=(h.header[1]-h.header[0]+16384)%16384;
  assert.ok(depth>=78&&depth<=80);
});

test("a guest returning to idle stops the worker timer and reports a normal exit",()=>{
  const h=workerHarness(2);
  h.run("fake.ended=()=>true; tick();");
  assert.equal(h.run("timer"),0);
  assert.equal(h.messages.at(-1).type,"ended");
});

test("fallback refill counts in-flight chunks and ignores duplicate consumption notifications",()=>{
  const h=workerHarness();
  h.run("ring=null; sendAudio(80); queuedConsumed=60; produceAudio(); produceAudio();");
  assert.deepEqual(h.mixes,[80,60]);
  h.run("queuedConsumed=100; produceAudio(); produceAudio();");
  assert.deepEqual(h.mixes,[80,60,40]);
});

test("44.1 kHz fractional samples remain bounded without clock drift",()=>{
  const h=workerHarness(2,44100);
  h.run("sendAudio(80); tick();");
  for(let i=0;i<10000;i++){h.advance(14);h.run("tick();");}
  assert.equal(h.header[2],0);
  assert.equal(h.header[6],80);
  const depth=(h.header[1]-h.header[0]+16384)%16384;
  assert.ok(depth>=3480&&depth<=3529,`buffer depth ${depth}`);
});
