// @ts-check
// The page and both workers import the same runtime contract. The release builder stamps this file.
export const PROTOCOL = 2;
export const BUILD = "dev";
export const WASM_BUILD = "dev";

/** @param {unknown} value @returns {value is Record<string, any>} */
function record(value) { return typeof value === "object" && value !== null; }
/** @param {unknown} value */
const uint = (value) => typeof value === "number" && Number.isInteger(value) && value >= 0 && value <= 0xffffffff;
/** @param {unknown} value */
const positive = (value) => uint(value) && Number(value) > 0;
/** @param {unknown} value */
const finite = (value) => typeof value === "number" && Number.isFinite(value);
/** @param {unknown} value */
const files = (value) => Array.isArray(value) && value.every((p) => Array.isArray(p) && p.length === 2 && typeof p[0] === "string" && p[1] instanceof Uint8Array);
/** @param {unknown} value @returns {value is Record<string, any>} */
export function isEnvelope(value) { return record(value) && value.protocol === PROTOCOL && value.build === BUILD; }

/** @param {unknown} value */
export function isToWorker(value) {
  if (!isEnvelope(value)) return false;
  const m = value;
  switch (m.type) {
    case "load": return typeof m.dir === "string" && typeof m.module === "string" && positive(m.width) && positive(m.height) &&
      files(m.files) && files(m.saves) && typeof m.jit === "boolean" &&
      (m.ring === null || (typeof SharedArrayBuffer !== "undefined" && m.ring instanceof SharedArrayBuffer)) &&
      (m.fonts === undefined || (Array.isArray(m.fonts) && m.fonts.every((p) => Array.isArray(p) && uint(p[0]) && p[1] instanceof Uint8Array))) &&
      (m.platform === undefined || typeof m.platform === "string") && (m.carrier === undefined || typeof m.carrier === "string");
    case "press": case "release": case "repeat": return uint(m.code) && (m.modifiers === undefined || uint(m.modifiers));
    case "event": return uint(m.evt) && uint(m.wp) && uint(m.dwp);
    case "pointer": return uint(m.event) && finite(m.x) && finite(m.y);
    case "buffered": return uint(m.frames) && (m.consumed === undefined || (Number.isSafeInteger(m.consumed) && m.consumed >= 0));
    case "saves": return positive(m.id);
    case "pause": return typeof m.paused === "boolean";
    default: return false;
  }
}

/** @param {unknown} value */
export function isFromWorker(value) {
  if (!isEnvelope(value)) return false;
  const m = value;
  switch (m.type) {
    case "ended": return true;
    case "loaded": return uint(m.rate) && (m.jit === undefined || typeof m.jit === "boolean");
    case "frame": return positive(m.width) && positive(m.height) && uint(m.generation) && m.pixels instanceof ArrayBuffer && m.pixels.byteLength === m.width * m.height * 4;
    case "audio": return uint(m.frames) && m.left instanceof ArrayBuffer && m.right instanceof ArrayBuffer && m.left.byteLength === m.frames * 4 && m.right.byteLength === m.frames * 4;
    case "saves": return positive(m.id) && files(m.files);
    case "error": return typeof m.message === "string";
    default: return false;
  }
}

/** @param {{ postMessage: Function }} target @param {object} message @param {Transferable[]} transfer */
export function sendToWorker(target, message, transfer = []) {
  const request = { ...message, protocol: PROTOCOL, build: BUILD };
  if (!isToWorker(request)) throw new Error("invalid worker request");
  target.postMessage(request, transfer);
}
