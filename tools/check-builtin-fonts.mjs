import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const fonts = path.join(root, 'QuoinUI/assets/fonts/quoin');
const locales = ['en', 'zh', 'ja', 'ko'];
const report = { generatedAt: new Date().toISOString(), fonts: [] };
for (const locale of locales) {
 const dir = path.join(fonts, locale);
 const manifest = JSON.parse(fs.readFileSync(path.join(dir, 'manifest.json'), 'utf8'));
 const samples = {
  en: 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789Àéñ',
  zh: '中文简体国字体测试，。！？',
  ja: '日本語ひらがなカタカナ漢字。',
  ko: '한국어한글가나다라마바사',
 }[locale];
 let previous;
 for (const entry of manifest.files) {
  const b = fs.readFileSync(path.join(dir, entry.file));
  const u16 = at => b.readUInt16LE(at);
  assert.equal(createHash('sha256').update(b).digest('hex'), entry.sha256);
  assert.equal(b.length, entry.bytes);
  assert.equal(b.toString('ascii', 0, 2), 'BF');
  assert.equal(b[2], 2);
  const width = u16(6), height = u16(8), count = u16(12);
  const rangesAt = 20 + ((u16(14) + 3) & ~3);
  const widthsAt = rangesAt + u16(16) * 4;
  const bitmapAt = widthsAt + ((u16(18) + 3) & ~3);
  const cell = u16(widthsAt), pitch = Math.ceil(width / 32) * 4;
  assert.equal(cell, entry.size);
  assert.equal(height / Math.ceil(count / 256), entry.size);
  assert.equal(bitmapAt + pitch * height, b.length);
  const map = new Map();
  let cursor = 0, frozen = false;
  for (let at = rangesAt; at < widthsAt; at += 4) {
    const base = u16(at), n = u16(at + 2);
    if (n === 0xffff || n === 0xfffe) { cursor = base; frozen = n === 0xfffe; continue; }
    assert(base + n <= 65536);
    for (let j = 0; j < n; j++) {
      const index = frozen ? cursor : cursor + j;
      assert(index < count);
      assert(!map.has(base + j), 'overlapping character ranges');
      map.set(base + j, index);
    }
    if (!frozen) cursor += n;
  }
  const coverage = [...map.keys()];
  if (previous) assert.deepEqual(coverage, previous, 'size coverage differs');
  previous = coverage;
  function hasInk(cp) {
    assert(map.has(cp), `missing U+${cp.toString(16)} in ${entry.file}`);
    const index = map.get(cp), x = (index % 256) * cell, y = Math.floor(index / 256) * cell;
    const visibleWidth = cp < u16(20) ? cell / 2 : cell;
    for (let dy = 0; dy < cell; dy++) for (let dx = 0; dx < visibleWidth; dx++) {
      const px = x + dx;
      if (b[bitmapAt + (height - 1 - y - dy) * pitch + (px >> 3)] & (128 >> (px & 7))) return true;
    }
    return false;
  }
  for (const ch of samples) assert(hasInk(ch.codePointAt(0)), `blank ${ch} in ${entry.file}`);
  assert(!hasInk(0x20), 'space must remain blank');
  report.fonts.push({ locale, file: entry.file, glyphs: count, mappedCodepoints: map.size, sampleCharactersWithInk: [...samples].length, bytes: b.length, passed: true });
 }
}
const at = process.argv.indexOf('--report');
if (at >= 0) fs.writeFileSync(path.resolve(process.argv[at + 1]), JSON.stringify(report, null, 2) + '\n');
console.log(JSON.stringify(report, null, 2));
