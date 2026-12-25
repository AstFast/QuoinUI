import test from "node:test";
import assert from "node:assert/strict";
import { diagnosticReport } from "../src/shared/diagnostics.js";
test("diagnostic export contains metrics and counts but excludes package data and bindings", () => {
  const report = diagnosticReport({ version:"test", stats:{fps:12, files:["secret"]}, settings:{jit:true,keymap:{secret:1}}, library:[{module:"private.mod",saveBytes:8,files:[123]}], environment:{opfs:true}, status:"ready" });
  const text = JSON.stringify(report);
  assert.equal(report.runtime.fps,12);
  assert.deepEqual(report.library,{applications:1,withSaves:1,saveBytes:8});
  assert.equal(report.preferences.jit,true);
  assert.equal(/secret|private|files|keymap/.test(text),false);
  assert.doesNotThrow(()=>JSON.parse(text));
});
