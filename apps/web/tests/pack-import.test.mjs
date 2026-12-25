import assert from "node:assert/strict";
import test from "node:test";
import { createImporter, moduleCandidates } from "../src/storage/pack-import.js";
const file = { name: "sample.mod", webkitRelativePath: "bundle/sample.mod", arrayBuffer: async () => new Uint8Array([1]).buffer };
function host(onWrite = () => {}) {
  const directories = new Map();
  const packs = {
    async removeEntry(name) { directories.delete(name); },
    async getDirectoryHandle(name) {
      const files = new Map(); directories.set(name, files);
      return { async getFileHandle(leaf) { return { async createWritable() { return { async write(bytes) { files.set(leaf, bytes); onWrite(); }, async close() {} }; } }; } };
    },
  };
  const library = { opfs: async () => packs, async commitSaveLayout(meta, files) { return this.store("packs", "readwrite", (store) => store.add({...meta,saveLayout:1,savePaths:files.map(([name])=>name)})); } };
  const importer = createImporter(library, { setTimeout });
  return { importer, directories, library };
}
test("selection preserves nested installation identity and prefers mod over dll", () => {
  const candidates = moduleCandidates([file, { name: "helper.dll", webkitRelativePath: "bundle/helper.dll" }]);
  assert.equal(candidates.length, 1);
  assert.equal(candidates[0].dir, "bundle");
  assert.equal(candidates[0].module, "sample.mod");
});
test("module discovery prefers mod per directory without losing dll-only games", () => {
  const candidates = moduleCandidates([file, {name:"helper.dll",webkitRelativePath:"bundle/helper.dll"}, {name:"other.dll",webkitRelativePath:"other/other.dll"}]);
  assert.deepEqual(candidates.map((item)=>item.module),["sample.mod","other.dll"]);
});

test("nested built-in imports recognise each game's Chinese-bracket screen size",()=>{
  const candidates=moduleCandidates([
    {...file,webkitRelativePath:"内置/阿帕奇【128×128】/c681_apache/sample.mod"},
    {...file,webkitRelativePath:"内置/弹球【176x220】/w109_marble/sample.mod"},
  ]);
  assert.deepEqual(candidates.map(({width,height})=>[width,height]),[[128,128],[176,220]]);
});

test("parent MIF accompanies its own module without importing another game's manifest",async()=>{
  const h=host();
  const make=(name,path,value)=>({name,webkitRelativePath:path,arrayBuffer:async()=>new Uint8Array([value]).buffer});
  const files=[make("app.mod","内置/game/100/app.mod",1),make("100.mif","内置/game/100.mif",2),make("101.mif","内置/game/101.mif",3)];
  const draft=await h.importer.buildDraft(files,moduleCandidates(files)[0]);
  const entries=h.directories.get(draft.stagedDirName);
  assert.deepEqual([...entries.keys()],["app.mod","100.mif"]);
  assert.equal(entries.get("100.mif")[0],2);
});

test("installed fs/mif layout is retained while same-directory manifest takes precedence",async()=>{
  const h=host();
  const make=(name,path,value)=>({name,webkitRelativePath:path,arrayBuffer:async()=>new Uint8Array([value]).buffer});
  const files=[make("app.mod","device/fs/mod/100/app.mod",1),make("100.mif","device/fs/mif/100.mif",2)];
  const draft=await h.importer.buildDraft(files,moduleCandidates(files)[0]);
  assert.equal(h.directories.get(draft.stagedDirName).get("100.mif")[0],2);
  files.push(make("100.mif","device/fs/mod/100/100.mif",3));
  const second=await h.importer.buildDraft(files,moduleCandidates(files)[0]);
  assert.equal(h.directories.get(second.stagedDirName).get("100.mif")[0],3);
});
test("same-name versions and repeated imports coexist without replacing legacy installations", async () => {
  const h = host();
  const metadata = new Map([["bundle/sample.mod", {key:"bundle/sample.mod"}]]);
  const fakeLibrary = { ...h.library, store: async (_table,_mode,fn)=>fn({get:key=>metadata.get(key),add:meta=>metadata.set(meta.key,meta)}), announceChange(){} };
  const importer = createImporter(fakeLibrary,{setTimeout});
  const results = await importer.installBatch([file],moduleCandidates([file]));
  assert.equal(results[0].status,"imported");
  const newer={...file,arrayBuffer:async()=>new Uint8Array([2]).buffer};
  await importer.installBatch([newer],moduleCandidates([newer]));
  assert.equal(metadata.size,3);
  assert.deepEqual(metadata.get("bundle/sample.mod"),{key:"bundle/sample.mod"});
  const versions=[...metadata.values()].filter(meta=>meta.installId);
  assert.notEqual(versions[0].key,versions[1].key);
  assert.notEqual(versions[0].dirName,versions[1].dirName);
  assert.equal(h.directories.get(versions[0].dirName).get("sample.mod")[0],1);
  assert.equal(h.directories.get(versions[1].dirName).get("sample.mod")[0],2);
});
test("batch installation commits successful stages, cleans failed stages and continues", async () => {
  const h = host();
  const metadata = new Map();
  const importer = createImporter({...h.library, store:async (_table,_mode,fn)=>fn({ get:key=>metadata.get(key), add:meta=>{if(meta.module==="bad.mod") throw new Error("quota"); metadata.set(meta.key,meta);} }), announceChange(){}},{setTimeout});
  const files = [file,{...file,name:"bad.mod",webkitRelativePath:"bad/bad.mod"},{...file,name:"last.mod",webkitRelativePath:"last/last.mod"}];
  const results = await importer.installBatch(files,moduleCandidates(files));
  assert.deepEqual(results.map(item=>item.status),["imported","failed","imported"]);
  assert.equal(metadata.size,2);
  assert.equal(h.directories.size,2);
  for(const meta of metadata.values()) assert.ok(h.directories.has(meta.dirName));
});
test("cancelled batches leave no installation or staging directory", async () => {
  const abort = new AbortController();
  const h = host(()=>abort.abort());
  let writes=0;
  const importer = createImporter({...h.library,store:async (_table,mode,fn)=>{if(mode==="readwrite") writes++; return fn({get:()=>null});},announceChange(){}},{setTimeout});
  const results=await importer.installBatch([file],moduleCandidates([file]),null,abort.signal);
  assert.equal(results.length,0);
  assert.equal(writes,0);
  assert.equal(h.directories.size,0);
});
test("cancelling during the final write removes the stage instead of returning a launchable draft", async () => {
  const abort = new AbortController();
  const h = host(() => abort.abort());
  await assert.rejects(h.importer.buildDraft([file], moduleCandidates([file])[0], null, abort.signal), { name: "AbortError" });
  assert.equal(h.directories.size, 0);
});
test("disposal during a pending file read removes any partial stage", async () => {
  let finish;
  const h = host();
  const pendingFile = { ...file, arrayBuffer: () => new Promise((resolve) => { finish = resolve; }) };
  const reading = h.importer.buildDraft([pendingFile], moduleCandidates([pendingFile])[0]);
  await new Promise((resolve) => setImmediate(resolve));
  h.importer.dispose();
  finish(new Uint8Array([1]).buffer);
  await assert.rejects(reading, { name: "AbortError" });
  assert.equal(h.directories.size, 0);
});
