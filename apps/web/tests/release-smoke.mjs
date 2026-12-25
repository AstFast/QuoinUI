// Verify generated artifacts without loading or executing any guest module.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { createHash } from "node:crypto";
import { pathToFileURL, fileURLToPath } from "node:url";
const root = fileURLToPath(new URL("../", import.meta.url));
const dist = path.resolve(root, "../../out/web");
const release = JSON.parse(fs.readFileSync(path.join(dist, "release.json"), "utf8"));
assert(release.assets.some((asset) => asset.url.endsWith(".wasm")));
assert(release.assets.some((asset) => asset.url.includes("/snippets/")));
for (const asset of release.assets) {
  const bytes = fs.readFileSync(path.join(dist, asset.url));
  assert.equal("sha256-" + createHash("sha256").update(bytes).digest("base64"), asset.integrity, asset.url);
}
const protocol = await import(pathToFileURL(path.join(dist, "protocol.js")).href);
assert.equal(protocol.BUILD, release.build);
const page = release.assets.find((asset) => /assets\/index-.*\.js/.test(asset.url));
assert(fs.readFileSync(path.join(dist, page.url), "utf8").includes(release.build));
const glue = await import(pathToFileURL(path.join(dist, "wasm/quoin_web.js")).href);
const wasmBytes = fs.readFileSync(path.join(dist, "wasm/quoin_web_bg.wasm"));
glue.initSync({ module: wasmBytes });
assert.equal(glue.buildId(), release.wasm);
const fontLicense = release.assets.find((asset) => asset.url.endsWith('licenses/Quoin-Regional-OFL.txt'));
assert(fontLicense, 'embedded fonts must ship their license');
assert(fs.readFileSync(path.join(dist, fontLicense.url), 'utf8').includes('SIL OPEN FONT LICENSE'));
const fontRoot = path.resolve(root, '../../assets/fonts/quoin');
for (const locale of ['en', 'zh', 'ja', 'ko']) {
  const localeRoot = path.join(fontRoot, locale);
  const fontManifest = JSON.parse(fs.readFileSync(path.join(localeRoot, 'manifest.json'), 'utf8'));
  assert.equal(fontManifest.license, 'OFL-1.1');
  for (const font of fontManifest.files) {
    const bytes = fs.readFileSync(path.join(localeRoot, font.file));
    assert.equal(createHash('sha256').update(bytes).digest('hex'), font.sha256);
    assert(wasmBytes.includes(bytes), `${font.file} must be embedded in the current WASM`);
    const info = glue.bbfInfo(bytes);
    assert.equal(info.version, 2);
    assert.equal(info.height, font.size);
    assert(info.glyphs > 0);
  }
}
const session = new glue.WebSession();
session.free();
const replies = [];
globalThis.self = { postMessage: (message) => replies.push(message) };
try {
  await import(pathToFileURL(path.join(dist, "worker.js")).href);
  await self.onmessage({ data: { type: "saves", id: 1, protocol: protocol.PROTOCOL, build: release.build } });
  assert(protocol.isFromWorker(replies[0]));
  assert.deepEqual(replies[0].files, []);
  await self.onmessage({ data: { type: "saves", id: 2, protocol: protocol.PROTOCOL, build: "old" } });
  assert.equal(replies[1].type, "error");
  assert.equal(replies[1].message, "protocolMismatch");
} finally { delete globalThis.self; }
console.log(`Verified ${release.assets.length} release assets, instantiated wasm, and checked the production worker protocol.`);
