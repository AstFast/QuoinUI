import { BUILD, PROTOCOL } from "../../public/protocol.js";

export function createFontClient({ isUpdatePending = () => false } = {}, platform = globalThis) {
  const { Worker, document } = platform;
  const URL = platform.URL || globalThis.URL;
  const setTimeout = (...args) => platform.setTimeout(...args);
  const clearTimeout = (...args) => platform.clearTimeout(...args);
  let disposed = false;
  let fontWorker = null;
  let fontSeq = 0;
  const fontWaiters = new Map();

  function failFontWorker(error) {
    for (const waiter of fontWaiters.values()) {
      clearTimeout(waiter.timer);
      waiter.reject(error);
    }
    fontWaiters.clear();
    fontWorker?.terminate();
    fontWorker = null;
  }

  function getFontWorker() {
    if (fontWorker) return fontWorker;
    fontWorker = new Worker(new URL("font-worker.js", document.baseURI), { type: "module" });
    fontWorker.onmessage = (event) => {
      const message = event.data || {};
      if (message.protocol !== PROTOCOL || message.build !== BUILD) { failFontWorker(new Error("protocolMismatch")); return; }
      const waiter = fontWaiters.get(message.id);
      if (!waiter) return;
      fontWaiters.delete(message.id);
      clearTimeout(waiter.timer);
      if (message.ok) waiter.resolve(message);
      else waiter.reject(new Error(message.error || "font conversion failed"));
    };
    fontWorker.onerror = (event) => failFontWorker(new Error(event.message || "font worker failed"));
    return fontWorker;
  }

  function fontCall(action, payload) {
    if (disposed) return Promise.reject(new Error("fontClientDisposed"));
    if (isUpdatePending()) return Promise.reject(new Error("updateRequired"));
    return new Promise((resolve, reject) => {
      const id = ++fontSeq;
      const timer = setTimeout(() => failFontWorker(new Error("font conversion timed out")), 30000);
      fontWaiters.set(id, { resolve, reject, timer });
      try {
        const worker = getFontWorker();
        const transfer = payload.bytes?.buffer ? [payload.bytes.buffer] : [];
        worker.postMessage({ id, action, ...payload, protocol: PROTOCOL, build: BUILD }, transfer);
      } catch (error) {
        failFontWorker(error);
      }
    });
  }

  return { call: fontCall, dispose() { disposed = true; failFontWorker(new Error("font client disposed")); } };
}
