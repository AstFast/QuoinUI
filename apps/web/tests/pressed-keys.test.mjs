import test from "node:test";
import assert from "node:assert/strict";
import { pressedKeyLabels } from "../src/ui/pressed-keys.js";
test("input display reports simultaneous guest keys and clears released keys", () => {
  const codes = new Set([0xe031,0xe035,0xe023,0xe02b]);
  assert.deepEqual(pressedKeyLabels(codes),["↑","OK","2","*"]);
  codes.delete(0xe031);
  assert.deepEqual(pressedKeyLabels(codes),["OK","2","*"]);
  codes.clear();
  assert.deepEqual(pressedKeyLabels(codes),[]);
  assert.deepEqual(pressedKeyLabels(new Set([0xabcd])),["0xABCD"]);
});
