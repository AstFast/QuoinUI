import assert from "node:assert/strict";
import test from "node:test";
import { createUpdateClient } from "../src/engine/update-client.js";
function host(saveFails = false) {
  const sent = [];
  let reloads = 0;
  let notices = 0;
  let registrations = 0;
  const waiting = { postMessage(message, ports) {
    sent.push(message);
    if (message.type === "version") queueMicrotask(() => ports[0].other.onmessage({ data: { version: "next" } }));
  } };
  const registration = new EventTarget();
  registration.waiting = waiting;
  const serviceWorker = new EventTarget();
  serviceWorker.controller = null;
  serviceWorker.register = async () => { registrations++; return registration; };
  serviceWorker.getRegistration = async () => registration;
  class Channel { constructor() { this.port1 = { close() {} }; this.port2 = { other: this.port1, close() {} }; } }
  const platform = new EventTarget();
  Object.assign(platform, { navigator: { serviceWorker }, document: { baseURI: "https://quoin.test/", readyState: "complete" },
    location: { reload: () => { reloads++; } }, MessageChannel: Channel, URL, setTimeout, clearTimeout, console });
  const engine = { leavePack: async () => { if (saveFails) throw new Error("disk full"); return true; }, noteUpdate: () => { notices++; } };
  const client = createUpdateClient(engine, platform);
  return { client, platform, serviceWorker, sent, reloads: () => reloads, notices: () => notices, registrations: () => registrations };
}
test("a failed final save never activates an update or reloads the page", async () => {
  const h = host(true);
  await assert.rejects(h.client.activate(), /disk full/);
  assert.deepEqual(h.sent, []);
  assert.equal(h.reloads(), 0);
  h.client.dispose();
});
test("activation waits for saving and a versioned worker handshake", async () => {
  const h = host();
  h.client.start();
  await h.client.activate();
  assert.deepEqual(h.sent, [{ type: "version" }, { type: "activate", version: "next" }]);
  h.serviceWorker.controller = {};
  h.serviceWorker.dispatchEvent(new Event("controllerchange"));
  assert.equal(h.reloads(), 1);
  h.client.dispose();
});
test("first install followed by another tab's update is detected without an intervening reload", async () => {
  const h = host();
  h.client.start();
  await new Promise((resolve) => setImmediate(resolve));
  const before = h.notices();
  h.serviceWorker.controller = {};
  h.serviceWorker.dispatchEvent(new Event("controllerchange"));
  assert.equal(h.notices(), before);
  h.serviceWorker.dispatchEvent(new Event("controllerchange"));
  assert.equal(h.notices(), before + 1);
  h.client.dispose();
  h.serviceWorker.dispatchEvent(new Event("controllerchange"));
  assert.equal(h.notices(), before + 1);
  await assert.rejects(h.client.activate(), /updateClientDisposed/);
});
