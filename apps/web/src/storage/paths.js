// Persisted installation identity takes precedence; legacy entries retain their original key.
export const keyOf = (pack) => pack.key || `${pack.dir || "."}/${pack.module}`;
// OPFS directory names may hold any file name the browser accepts, so the cache keeps every pack
// entry byte-for-byte as it was imported. A sanitising mapping used to rewrite non-ASCII and
// spaced names to underscores: the cached copy then no longer answered the module name on the
// next launch, and two distinct names could even land on the same entry. The directory itself is
// named from a 64-bit hash of the full library key so different packs cannot share a directory.
function hashKey(text) {
  let first = 0x811c9dc5;
  let second = 0x9e3779b9;
  for (let at = 0; at < text.length; at++) {
    const code = text.charCodeAt(at);
    first = Math.imul(first ^ code, 0x01000193) >>> 0;
    second = Math.imul(second ^ (code + at), 0x85ebca6b) >>> 0;
  }
  return `${first.toString(16).padStart(8, "0")}${second.toString(16).padStart(8, "0")}`;
}
export const cacheDirName = (key) => `pack-${hashKey(key)}`;
export const pathParts = (path) =>
  path
    .split(/[\\/]/)
    .filter((part) => part && part !== "." && part !== "..");

