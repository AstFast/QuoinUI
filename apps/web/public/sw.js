// The release builder fills the complete inventory, including wasm and generated snippets.
const VERSION = "dev";
const CORE = [];
const base = new URL("./", self.location.href);
const prefix = `quoin-release-${encodeURIComponent(base.pathname)}-`;
const CACHE = prefix + VERSION;
const managed = new Set(CORE.map((asset) => new URL(asset.url, base).href));

self.addEventListener("install", (event) => {
  event.waitUntil((async () => {
    if (!CORE.length) throw new Error("release inventory missing");
    const cache = await caches.open(CACHE);
    try {
      // Integrity checks reject a partial deployment instead of combining different releases.
      await cache.addAll(CORE.map((asset) => new Request(new URL(asset.url, base), { cache: "reload", integrity: asset.integrity })));
    } catch (error) {
      await caches.delete(CACHE);
      throw error;
    }
    // Updates wait until the page has saved its live session and explicitly requests activation.
  })());
});

self.addEventListener("message", (event) => {
  if (event.data?.type === "activate" && event.data.version === VERSION) event.waitUntil(self.skipWaiting());
  if (event.data?.type === "version") event.ports[0]?.postMessage({ version: VERSION });
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith(prefix) && key !== CACHE) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== base.origin || !url.pathname.startsWith(base.pathname)) return;
  const key = new URL(url.href);
  key.search = "";
  const navigation = request.mode === "navigate";
  if (!navigation && !managed.has(key.href)) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    const response = await cache.match(navigation ? new URL("index.html", base).href : key.href);
    // Never fall back to an arbitrary network version of a file from this release.
    return response || new Response("Release cache is incomplete; reload online.", { status: 503 });
  })());
});
