import assert from "node:assert/strict";
import test from "node:test";
import { BUILD, PROTOCOL, isFromWorker, isToWorker, sendToWorker } from "../public/protocol.js";
const envelope = (m) => ({ ...m, build: BUILD, protocol: PROTOCOL });
test("protocol rejects incompatible builds, unknown types and incomplete payloads", () => {
  assert(!isFromWorker({ type: "loaded", rate: 44100 }));
  assert(!isFromWorker({ ...envelope({ type: "loaded", rate: 44100 }), build: "older" }));
  assert(!isFromWorker(envelope({ type: "unknown" })));
  assert(!isFromWorker(envelope({ type: "frame", width: 2, height: 2, generation: 1, pixels: new ArrayBuffer(4) })));
  assert(!isToWorker(envelope({ type: "pause", paused: "false" })));
  assert(!isToWorker(envelope({ type: "saves" })));
  assert(!isToWorker(envelope({ type: "buffered", frames: 0, consumed: -1 })));
  assert(!isToWorker(envelope({ type: "buffered", frames: 0, consumed: NaN })));
  assert(isToWorker(envelope({ type: "buffered", frames: 0, consumed: 2 ** 32 + 1 })));
  assert(!isToWorker(envelope({ type: "event", evt: 1, wp: NaN, dwp: 0 })));
});
test("valid payloads cross the boundary with version and request identity", () => {
  let sent;
  sendToWorker({ postMessage: (m) => { sent = m; } }, { type: "saves", id: 7 });
  assert(isToWorker(sent));
  assert(isFromWorker(envelope({ type: "saves", id: 7, files: [["save", new Uint8Array([1])]] })));
  assert.throws(() => sendToWorker({ postMessage() {} }, { type: "pause", paused: 1 }), /invalid/);
});
