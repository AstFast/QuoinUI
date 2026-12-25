import test from "node:test";
import assert from "node:assert/strict";
import { mergeInitialSaves, isInitialSave } from "../src/storage/save-baseline.js";
test("initial save files coexist with newer writes without copying arbitrary resources",()=>{
  const source=[["s0.save",new Uint8Array(8164)],["s1.save",new Uint8Array(6973)],["folder/slot.SAV",new Uint8Array([3])],["app.mod",new Uint8Array(10)],["assets.dat",new Uint8Array(20)]];
  const merged=mergeInitialSaves(source,[["s0.save",new Uint8Array([9])],["test.dat",new Uint8Array(4)]]);
  assert.deepEqual(merged.map(([name,bytes])=>[name,bytes.length]),[["s0.save",1],["s1.save",6973],["folder/slot.SAV",1],["test.dat",4]]);
  assert.equal(isInitialSave("images.png"),false);
});
