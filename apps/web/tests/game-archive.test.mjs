import test from 'node:test';
import assert from 'node:assert/strict';
import { deflateRawSync } from 'node:zlib';
import { makeZip } from '../src/storage/save-archive.js';
import { expandGameFiles } from '../src/storage/game-archive.js';
import { moduleCandidates, createImporter } from '../src/storage/pack-import.js';
const zip = (name, entries) => new File([makeZip(entries.map(([path,text])=>[path,new TextEncoder().encode(text)]))],name);
test('ordinary DEFLATE ZIP game files decompress correctly',async()=>{
  const name='fs/mod/42/main.mod';
  const payload=new TextEncoder().encode('compressed module '.repeat(200));
  const original=new Uint8Array(await makeZip([[name,payload]]).arrayBuffer());
  const headerLength=30+new TextEncoder().encode(name).length;
  const local=original.slice(0,headerLength);
  const central=original.slice(headerLength+payload.length,-22);
  const end=original.slice(-22);
  const compressed=deflateRawSync(payload);
  const lv=new DataView(local.buffer),cv=new DataView(central.buffer),ev=new DataView(end.buffer);
  lv.setUint16(8,8,true);lv.setUint32(18,compressed.length,true);
  cv.setUint16(10,8,true);cv.setUint32(20,compressed.length,true);
  ev.setUint32(16,local.length+compressed.length,true);
  const files=await expandGameFiles([new File([local,compressed,central,end],'compressed.zip')]);
  assert.equal(await files[0].text(),new TextDecoder().decode(payload));
});
test('multiple ZIPs retain resources, manifests and separate identically named packages',async()=>{
  const files=await expandGameFiles([zip('a.zip',[['fs/mod/42/main.mod','one'],['fs/mod/42/assets/a.dat','art'],['fs/mif/42.mif','manifest']]),zip('b.zip',[['fs/mod/42/main.mod','two']])]);
  const candidates=moduleCandidates(files);
  assert.equal(candidates.length,2);
  assert.notEqual(candidates[0].dirPath,candidates[1].dirPath);
  assert(files.some(file=>file.webkitRelativePath.endsWith('/fs/mod/42/assets/a.dat')));
  assert(files.some(file=>file.webkitRelativePath.endsWith('/fs/mif/42.mif')));
  assert.equal(await candidates[0].file.text(),'one');
});
test('folder files pass through; traversal, corrupt ZIP and cancellation reject',async()=>{
  const file=new File(['resource'],'a.dat');
  assert.equal((await expandGameFiles([file]))[0],file);
  const resourceZip=new File(['opaque game resource'],'resource.zip');
  Object.defineProperty(resourceZip,'webkitRelativePath',{value:'game/assets/resource.zip'});
  assert.equal((await expandGameFiles([resourceZip]))[0],resourceZip);
  await assert.rejects(expandGameFiles([zip('bad.zip',[['../escape.mod','x']])]),/badZip/);
  await assert.rejects(expandGameFiles([new File(['broken'],'bad.zip')]),/badZip/);
  const controller=new AbortController();controller.abort();
  await assert.rejects(expandGameFiles([file],controller.signal),{name:'AbortError'});
});
test('ZIP expansion feeds the existing importer with MIF and nested resource bytes',async()=>{
  const files=await expandGameFiles([zip('game.zip',[['fs/mod/42/main.mod','module'],['fs/mod/42/assets/a.dat','art'],['fs/mif/42.mif','manifest']])]);
  const written=new Map();
  const directory=(prefix='')=>({
    async getDirectoryHandle(name){return directory(`${prefix}${name}/`);},
    async getFileHandle(name){return {async createWritable(){return {async write(bytes){written.set(prefix+name,new TextDecoder().decode(bytes));},async close(){}};}};},
  });
  const importer=createImporter({opfs:async()=>({async removeEntry(){},async getDirectoryHandle(){return directory();}})},{setTimeout});
  const draft=await importer.buildDraft(files,moduleCandidates(files)[0]);
  assert.equal(draft.fileCount,3);
  assert.equal(written.get('main.mod'),'module');
  assert.equal(written.get('assets/a.dat'),'art');
  assert.equal(written.get('42.mif'),'manifest');
});
