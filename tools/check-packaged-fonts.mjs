// Inspect final artifacts, including deployments copied outside the source tree.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ui = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const targets = [];
for (let i = 0; i < args.length; i += 2) {
  assert(['--qt', '--web'].includes(args[i]) && args[i + 1], 'Usage: --qt <exe> --web <dist>');
  targets.push({ kind: args[i], file: path.resolve(args[i + 1]) });
}
assert(targets.length, 'Supply at least one packaged artifact: --qt <exe> or --web <dist>');
for (const target of targets) {
  if (target.kind === '--qt') {
    const config = path.join(path.dirname(target.file), 'qt.conf');
    if (fs.existsSync(config)) {
      assert(!/^\s*(?:Prefix|Plugins|QmlImports)\s*=\s*(?:[A-Za-z]:|[/\\])/m.test(fs.readFileSync(config, 'utf8')), 'Qt deployment paths must be relative');
    }
  }
  const bytes = fs.readFileSync(target.kind === '--qt' ? target.file : path.join(target.file, 'wasm/quoin_web_bg.wasm'));
  let glue;
  if (target.kind === '--web') {
    glue = await import(pathToFileURL(path.join(target.file, 'wasm/quoin_web.js')).href);
    glue.initSync({ module: bytes });
    assert(fs.readFileSync(path.join(target.file, 'licenses/Quoin-Regional-OFL.txt'), 'utf8').includes('SIL OPEN FONT LICENSE'));
  }
  let count = 0;
  for (const locale of ['en', 'zh', 'ja', 'ko']) {
    const root = path.join(ui, 'assets/fonts/quoin', locale);
    const manifest = JSON.parse(fs.readFileSync(path.join(root, 'manifest.json'), 'utf8'));
    for (const font of manifest.files) {
      const face = fs.readFileSync(path.join(root, font.file));
      assert.equal(createHash('sha256').update(face).digest('hex'), font.sha256, font.file);
      assert(bytes.includes(face), `${target.file} is missing embedded ${font.file}`);
      if (glue) {
        const info = glue.bbfInfo(face);
        assert.equal(info.version, 2);
        assert.equal(info.height, font.size);
        assert(info.glyphs > 0);
      }
      ++count;
    }
  }
  assert.equal(count, 16);
  console.log(`Verified all ${count} embedded regional fonts in ${target.file}`);
}
