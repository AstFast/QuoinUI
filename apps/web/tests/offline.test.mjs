import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import test from "node:test";
const assets = ["index.html", "worker.js", "wasm/quoin_web.js", "wasm/quoin_web_bg.wasm"].map((name) => ({ url: "./" + name, integrity: "sha256-test" }));
const source = readFileSync(new URL("../public/sw.js", import.meta.url), "utf8")
  .replace('const VERSION = "dev";', 'const VERSION = "next";')
  .replace("const CORE = [];", "const CORE = " + JSON.stringify(assets) + ";");
function host(fail = false) {
  const listeners = {};
  const stores = new Map([["quoin-release-%2Fapp%2F-old", new Map()]]);
  let activated = 0;
  let requests = [];
  const caches = {
    keys: async () => [...stores.keys()],
    delete: async (key) => stores.delete(key),
    open: async (key) => {
      if (!stores.has(key)) stores.set(key, new Map());
      const values = stores.get(key);
      return {
        addAll: async (items) => {
          requests = items;
          if (fail) throw new Error("partial deployment");
          for (const item of items) values.set(item.url, new Response("pinned:" + item.url));
        },
        match: async (url) => values.get(String(url))?.clone(),
      };
    },
  };
  const self = { location: new URL("https://quoin.test/app/sw.js"), clients: { claim: async () => {} },
    skipWaiting: async () => { activated++; }, addEventListener: (type, handler) => { listeners[type] = handler; } };
  vm.runInNewContext(source, { self, caches, URL, Request, Response, Set, encodeURIComponent });
  return { stores, requests: () => requests, activated: () => activated,
    dispatch: async (type, data = {}) => {
      let result;
      listeners[type]({ ...data, waitUntil: (promise) => { result = promise; }, respondWith: (promise) => { result = promise; } });
      return await result;
    },
  };
}
test("an incomplete release fails installation and retains the old cache", async () => {
  const h = host(true);
  await assert.rejects(h.dispatch("install"), /partial/);
  assert(h.stores.has("quoin-release-%2Fapp%2F-old"));
  assert(!h.stores.has("quoin-release-%2Fapp%2F-next"));
  assert.equal(h.activated(), 0);
});
test("a complete install includes wasm, waits for approval, and serves only pinned bytes", async () => {
  const h = host();
  await h.dispatch("install");
  assert(h.requests().some((request) => request.url.endsWith(".wasm")));
  assert(h.requests().every((request) => request.integrity === "sha256-test"));
  assert.equal(h.activated(), 0);
  const response = await h.dispatch("fetch", { request: { method: "GET", mode: "cors", url: "https://quoin.test/app/worker.js?cache=old" } });
  assert.equal(await response.text(), "pinned:https://quoin.test/app/worker.js");
  await h.dispatch("message", { data: { type: "activate", version: "wrong" } });
  assert.equal(h.activated(), 0);
  await h.dispatch("message", { data: { type: "activate", version: "next" } });
  assert.equal(h.activated(), 1);
  await h.dispatch("activate");
  assert(!h.stores.has("quoin-release-%2Fapp%2F-old"));
});
