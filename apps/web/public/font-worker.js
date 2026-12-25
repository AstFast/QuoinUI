// Font conversion off the page thread: the wasm module already ships for the game worker, and a
// second instance here turns a TTF/OTF into BBF without freezing the library or player UI.
import { BUILD, WASM_BUILD, PROTOCOL, isEnvelope } from "./protocol.js";
import init, { makeBbf, bbfInfo, buildId } from "./wasm/quoin_web.js";

let ready = null;
const ensure = () => (ready ||= init());

self.onmessage = async (event) => {
  const { id, action, bytes, jobs } = event.data || {};
  try {
    if (!isEnvelope(event.data)) throw new Error("protocolMismatch");
    await ensure();
    if (WASM_BUILD !== "dev" && buildId() !== WASM_BUILD) throw new Error("wasmMismatch");
    if (action === "inspect") {
      const info = bbfInfo(new Uint8Array(bytes));
      self.postMessage({ id, protocol: PROTOCOL, build: BUILD, ok: true, info });
      return;
    }
    if (action === "rasterize") {
      const input = new Uint8Array(bytes);
      const results = [];
      const transfer = [];
      for (const job of jobs || []) {
        const out = makeBbf(input, job.size);
        const copy = out.slice();
        results.push({ name: job.name, size: job.size, bytes: copy });
        transfer.push(copy.buffer);
      }
      self.postMessage({ id, protocol: PROTOCOL, build: BUILD, ok: true, results }, transfer);
      return;
    }
    throw new Error("unknown font action");
  } catch (error) {
    self.postMessage({ id, protocol: PROTOCOL, build: BUILD, ok: false, error: String((error && error.message) || error) });
  }
};
