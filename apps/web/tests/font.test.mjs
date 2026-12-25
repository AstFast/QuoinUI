import assert from "node:assert/strict";
import test from "node:test";
import { BUILD, PROTOCOL } from "../public/protocol.js";
import { createFontClient } from "../src/engine/font-client.js";
function host(throws = false) {
  let timeout;
  let terminated = 0;
  const workers = [];
  class Worker {
    constructor() { workers.push(this); }
    postMessage(message) { this.message = message; if (throws) throw new Error("transfer failed"); }
    terminate() { terminated++; }
  }
  const platform = { Worker, URL, document: { baseURI: "https://quoin.test/" },
    setTimeout: (fn) => { timeout = fn; return 1; }, clearTimeout() {} };
  const client = createFontClient({}, platform);
  return { client, workers, timeout: () => timeout(), terminated: () => terminated };
}
test("a stuck font job times out and a later job uses a fresh worker", async () => {
  const h = host();
  const rejected = assert.rejects(h.client.call("inspect", { bytes: new Uint8Array([1]) }), /timed out/);
  h.timeout();
  await rejected;
  assert.equal(h.terminated(), 1);
  const next = h.client.call("inspect", { bytes: new Uint8Array([1]) });
  assert.equal(h.workers.length, 2);
  const worker = h.workers[1];
  worker.onmessage({ data: { id: worker.message.id, protocol: PROTOCOL, build: BUILD, ok: true, info: { height: 16 } } });
  assert.equal((await next).info.height, 16);
  h.client.dispose();
});
test("synchronous transfer errors terminate the font worker", async () => {
  const h = host(true);
  await assert.rejects(h.client.call("inspect", { bytes: new Uint8Array([1]) }), /transfer failed/);
  assert.equal(h.terminated(), 1);
});
test("disposal rejects pending jobs and prevents new work", async () => {
  const h = host();
  const rejected = assert.rejects(h.client.call("inspect", { bytes: new Uint8Array([1]) }), /disposed/);
  h.client.dispose();
  await rejected;
  await assert.rejects(h.client.call("inspect", {}), /fontClientDisposed/);
});
