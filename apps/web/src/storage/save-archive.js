export const MAX_SAVE_FILE = 16 * 1024 * 1024;
export const MAX_SAVE_TOTAL = 32 * 1024 * 1024;
export const MAX_ARCHIVE_BYTES = 40 * 1024 * 1024;

const CRC_TABLE = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});

export function crc32(bytes) {
  let c = 0xffffffff;
  for (const byte of bytes) c = CRC_TABLE[(c ^ byte) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

export function makeZip(entries) {
  const encoder = new TextEncoder();
  const now = new Date();
  const time =
    ((now.getHours() << 11) | (now.getMinutes() << 5) | (now.getSeconds() >> 1)) & 0xffff;
  const date =
    (((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate()) & 0xffff;
  const locals = [];
  const centrals = [];
  let offset = 0;
  for (const [name, data] of entries) {
    const nameBytes = encoder.encode(name);
    const crc = crc32(data);
    const local = new Uint8Array(30 + nameBytes.length + data.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(6, 0x0800, true);
    lv.setUint16(10, time, true);
    lv.setUint16(12, date, true);
    lv.setUint32(14, crc, true);
    lv.setUint32(18, data.length, true);
    lv.setUint32(22, data.length, true);
    lv.setUint16(26, nameBytes.length, true);
    local.set(nameBytes, 30);
    local.set(data, 30 + nameBytes.length);
    const central = new Uint8Array(46 + nameBytes.length);
    const cv = new DataView(central.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint16(8, 0x0800, true);
    cv.setUint16(12, time, true);
    cv.setUint16(14, date, true);
    cv.setUint32(16, crc, true);
    cv.setUint32(20, data.length, true);
    cv.setUint32(24, data.length, true);
    cv.setUint16(28, nameBytes.length, true);
    cv.setUint32(42, offset, true);
    central.set(nameBytes, 46);
    locals.push(local);
    centrals.push(central);
    offset += local.length;
  }
  const centralSize = centrals.reduce((sum, part) => sum + part.length, 0);
  const end = new Uint8Array(22);
  const ev = new DataView(end.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, entries.length, true);
  ev.setUint16(10, entries.length, true);
  ev.setUint32(12, centralSize, true);
  ev.setUint32(16, offset, true);
  return new Blob([...locals, ...centrals, end], { type: "application/zip" });
}


function safeSaveName(name) {
  const parts = name.replaceAll("\\", "/").split("/");
  if (parts[0] === "" || parts.some((p) => p === ".." || /[:\x00]/.test(p))) throw new Error("badZip");
  const clean = parts.filter((p) => p && p !== ".").join("/");
  if (!clean) throw new Error("badZip");
  return clean;
}

// Stop the decompressor while it is producing bytes, before collecting an oversized output.
export async function readLimited(stream, limit) {
  const reader = stream.getReader();
  const chunks = [];
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > limit) throw new Error("tooBig");
      chunks.push(value);
    }
  } catch (error) {
    try { await reader.cancel(error); } catch {}
    throw error;
  } finally {
    reader.releaseLock();
  }
  const output = new Uint8Array(size);
  let at = 0;
  for (const chunk of chunks) { output.set(chunk, at); at += chunk.byteLength; }
  return output;
}

export async function readZip(bytes, limits = {}) {
  const maxArchive = limits.archive ?? MAX_ARCHIVE_BYTES;
  const maxFile = limits.file ?? MAX_SAVE_FILE;
  const maxTotal = limits.total ?? MAX_SAVE_TOTAL;
  const maxEntries = limits.entries ?? 4096;
  if (bytes.byteLength > maxArchive) throw new Error("tooBig");
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const has = (at, len) => Number.isSafeInteger(at) && at >= 0 && at + len <= bytes.length;
  let eocd = -1;
  for (let at = bytes.length - 22; at >= Math.max(0, bytes.length - 22 - 65535); at--) {
    if (view.getUint32(at, true) === 0x06054b50 && at + 22 + view.getUint16(at + 20, true) === bytes.length) { eocd = at; break; }
  }
  if (eocd < 0) throw new Error("badZip");
  const count = view.getUint16(eocd + 10, true);
  const cdSize = view.getUint32(eocd + 12, true);
  const cdOffset = view.getUint32(eocd + 16, true);
  if (view.getUint16(eocd + 4, true) || view.getUint16(eocd + 6, true) ||
      view.getUint16(eocd + 8, true) !== count || count > maxEntries || cdOffset + cdSize !== eocd) throw new Error("badZip");
  const out = [];
  const names = new Set();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let total = 0;
  let p = cdOffset;
  for (let i = 0; i < count; i++) {
    if (!has(p, 46) || p + 46 > eocd || view.getUint32(p, true) !== 0x02014b50) throw new Error("badZip");
    const flags = view.getUint16(p + 8, true);
    const method = view.getUint16(p + 10, true);
    const crc = view.getUint32(p + 16, true);
    const csize = view.getUint32(p + 20, true);
    const usize = view.getUint32(p + 24, true);
    const nameLen = view.getUint16(p + 28, true);
    const recordLen = 46 + nameLen + view.getUint16(p + 30, true) + view.getUint16(p + 32, true);
    const localAt = view.getUint32(p + 42, true);
    if (flags & 1 || view.getUint16(p + 34, true) || p + recordLen > eocd) throw new Error("badZip");
    const kind = (view.getUint32(p + 38, true) >>> 16) & 0xf000;
    if (kind && kind !== 0x8000 && kind !== 0x4000) throw new Error("badZip");
    const rawName = bytes.subarray(p + 46, p + 46 + nameLen);
    const name = decoder.decode(rawName);
    p += recordLen;
    safeSaveName(name.replace(/\/$/, ""));
    if (name.endsWith("/") || name.startsWith("__MACOSX/") || name.split("/").pop().startsWith("._")) continue;
    if (usize > maxFile || total + usize > maxTotal) throw new Error("tooBig");
    if (!has(localAt, 30) || view.getUint32(localAt, true) !== 0x04034b50 ||
        view.getUint16(localAt + 6, true) !== flags || view.getUint16(localAt + 8, true) !== method) throw new Error("badZip");
    const lName = view.getUint16(localAt + 26, true);
    const dataAt = localAt + 30 + lName + view.getUint16(localAt + 28, true);
    if (!has(dataAt, csize) || dataAt + csize > cdOffset ||
        decoder.decode(bytes.subarray(localAt + 30, localAt + 30 + lName)) !== name) throw new Error("badZip");
    const key = safeSaveName(name);
    if (names.has(key.toLowerCase())) throw new Error("badZip");
    const raw = bytes.subarray(dataAt, dataAt + csize);
    let data;
    if (method === 0) {
      if (csize !== usize) throw new Error("badZip");
      data = raw.slice();
    } else if (method === 8) {
      const stream = new Blob([raw]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
      data = await readLimited(stream, Math.min(maxFile, maxTotal - total, usize));
    } else throw new Error("badZip");
    if (data.length !== usize || crc32(data) !== crc) throw new Error("badZip");
    names.add(key.toLowerCase());
    total += data.length;
    out.push([key, data]);
  }
  if (p !== eocd) throw new Error("badZip");
  return out;
}
