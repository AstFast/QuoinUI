import assert from "node:assert/strict";
import test from "node:test";
import { createLibrary } from "../src/storage/browser-library.js";
function host() {
  const requests = [];
  let closed = 0;
  let channelsClosed = 0;
  const indexedDB = { open() {
    const database = {
      close() { closed++; },
      transaction() {
        const tx = { objectStore() { return { getAll() {
          const req = { result: [] }; queueMicrotask(() => tx.oncomplete()); return req;
        } }; } };
        return tx;
      },
    };
    const request = { result: database }; requests.push(request); return request;
  } };
  class Channel extends EventTarget { close() { channelsClosed++; } postMessage() {} }
  const library = createLibrary({ indexedDB, navigator: {}, BroadcastChannel: Channel });
  return { library, requests, finish() { for (const request of requests) request.onsuccess(); }, closed: () => closed, channelsClosed: () => channelsClosed };
}
test("parallel library reads share a single database connection", async () => {
  const h = host();
  const reading = Promise.all([h.library.allPacks(), h.library.allSaves()]);
  const opens = h.requests.length;
  h.finish();
  await reading;
  assert.equal(opens, 1);
  h.library.dispose();
  assert.equal(h.closed(), 1);
});
test("disposal closes a connection that finishes opening late", async () => {
  const h = host();
  const reading = h.library.allPacks();
  const rejected = assert.rejects(reading, /libraryDisposed/);
  h.library.dispose();
  h.finish();
  await rejected;
  assert.equal(h.closed(), 1);
  await assert.rejects(h.library.allPacks(), /libraryDisposed/);
  await assert.rejects(h.library.opfs(), /libraryDisposed/);
  h.library.dispose();
  assert.equal(h.channelsClosed(), 1);
});
