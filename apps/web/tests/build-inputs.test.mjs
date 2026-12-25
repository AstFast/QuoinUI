import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, utimesSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { latestWasmInput } from '../build/inputs.mjs';

test('embedded BBF changes invalidate a UI-only WASM build', () => {
  const dir = mkdtempSync(path.join(tmpdir(), 'quoin-font-inputs-'));
  try {
    const root = path.join(dir, 'QuoinUI/apps/web');
    const core = path.join(dir, 'QuoinHLE');
    const fonts = path.join(dir, 'QuoinUI/assets/fonts/quoin');
    mkdirSync(root, { recursive: true });
    mkdirSync(core, { recursive: true });
    mkdirSync(fonts, { recursive: true });
    for (const name of ['entry.rs', 'wasm_jit.rs', 'Cargo.toml', 'Cargo.lock']) {
      const file = path.join(root, name);
      writeFileSync(file, '');
      utimesSync(file, 1000, 1000);
    }
    const font = path.join(fonts, 'test.bbf');
    writeFileSync(font, 'BF');
    utimesSync(font, 2000, 2000);
    assert.equal(latestWasmInput(root), 2000000);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
