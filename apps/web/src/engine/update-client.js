import { withTimeout } from "../shared/timeout.js";

export function createUpdateClient(engine, platform = globalThis) {
  const { navigator, document, location, MessageChannel } = platform;
  const workers = navigator.serviceWorker;
  const URL = platform.URL || globalThis.URL;
  const removers = [];
  let disposed = false;
  let started = false;
  let controlled = !!workers?.controller;
  let reloadForUpdate = false;
  const listen = (target, type, run) => {
    target.addEventListener(type, run);
    removers.push(() => target.removeEventListener(type, run));
  };
  const announce = () => { if (!disposed) engine.noteUpdate(); };
  async function register() {
    if (disposed) return;
    try {
      const registration = await workers.register(new URL("sw.js", document.baseURI), {
        scope: new URL("./", document.baseURI).href, updateViaCache: "none",
      });
      if (disposed) return;
      if (registration.waiting) announce();
      listen(registration, "updatefound", () => {
        const installing = registration.installing;
        if (!installing) return;
        listen(installing, "statechange", () => {
          if (installing.state === "installed" && workers.controller) announce();
        });
      });
    } catch (error) { platform.console?.warn("quoin: offline cache unavailable", error); }
  }
  return {
    start() {
      if (started || disposed || !workers) return;
      started = true;
      listen(workers, "controllerchange", () => {
        if (reloadForUpdate) location.reload();
        else if (controlled) announce();
        controlled = !!workers.controller;
      });
      if (document.readyState === "complete") void register();
      else listen(platform, "load", () => { void register(); });
    },
    async activate() {
      if (disposed) throw new Error("updateClientDisposed");
      if (!(await engine.leavePack())) return;
      if (disposed) return;
      const registration = await workers?.getRegistration(new URL("./", document.baseURI).href);
      const waiting = registration?.waiting;
      if (!waiting) { location.reload(); return; }
      const channel = new MessageChannel();
      try {
        const version = await withTimeout(new Promise((resolve) => {
          channel.port1.onmessage = (event) => resolve(event.data.version);
          waiting.postMessage({ type: "version" }, [channel.port2]);
        }), 3000, "update worker timed out", platform);
        if (disposed) return;
        reloadForUpdate = true;
        waiting.postMessage({ type: "activate", version });
      } finally { channel.port1.close(); channel.port2.close(); }
    },
    dispose() {
      disposed = true;
      for (const remove of removers.splice(0)) remove();
    },
  };
}
