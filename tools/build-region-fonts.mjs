import { createHash } from 'node:crypto';
import { mkdirSync, writeFileSync, readFileSync, existsSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const commit = '523d033d6cb47f4a80c58a35753646f5c3608a78';
const base = `https://raw.githubusercontent.com/notofonts/noto-cjk/${commit}/Sans/OTF`;
const sourceDir = path.join(root, '_scratch/font-sources');
const outputDir = path.join(root, 'QuoinUI/assets/fonts/quoin');
const cliCandidates = [
  path.join(root, 'QuoinUI/out/cargo/release/quoin.exe'),
  path.join(root, 'QuoinUI/target/release/quoin.exe'),
  path.join(root, '_scratch/QuoinUI-build-cache/target/release/quoin.exe'),
];
const cli = cliCandidates.find(existsSync);
if (!cli) throw new Error(`quoin.exe not found; checked: ${cliCandidates.join(', ')}`);
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const download = async url => {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${response.status}: ${url}`);
  return Buffer.from(await response.arrayBuffer());
};
const fonts = [
  {
    id: 'en', family: 'IBM Plex Sans', license: 'OFL-1.1',
    source: path.join(root, 'QuoinUI/assets/fonts/ibm-plex-sans/fonts/complete/ttf/IBMPlexSans-Regular.ttf'),
    ranges: ['0x20-0x024f'],
    licensePath: path.join(root, 'QuoinUI/assets/fonts/ibm-plex-sans/LICENSE.txt'),
  },
  {
    id: 'zh', family: 'Noto Sans CJK SC', license: 'OFL-1.1',
    url: `${base}/SimplifiedChinese/NotoSansCJKsc-Regular.otf`,
    source: path.join(sourceDir, 'NotoSansCJKsc-Regular.otf'),
    ranges: ['0x20-0x007e', '0x3000-0x303f', '0x3400-0x4dbf', '0x4e00-0x9fff', '0xff00-0xffef'],
  },
  {
    id: 'ja', family: 'Noto Sans CJK JP', license: 'OFL-1.1',
    url: `${base}/Japanese/NotoSansCJKjp-Regular.otf`,
    source: path.join(sourceDir, 'NotoSansCJKjp-Regular.otf'),
    ranges: ['0x20-0x007e', '0x3000-0x30ff', '0x3400-0x4dbf', '0x4e00-0x9fff', '0xff00-0xffef'],
  },
  {
    id: 'ko', family: 'Noto Sans CJK KR', license: 'OFL-1.1',
    url: `${base}/Korean/NotoSansCJKkr-Regular.otf`,
    source: path.join(sourceDir, 'NotoSansCJKkr-Regular.otf'),
    ranges: ['0x20-0x007e', '0x1100-0x11ff', '0x3130-0x318f', '0x3400-0x4dbf', '0x4e00-0x9fff', '0xac00-0xd7af', '0xf900-0xfaff'],
  },
];

mkdirSync(sourceDir, { recursive: true });
for (const font of fonts) {
  if (font.url && !existsSync(font.source)) writeFileSync(font.source, await download(font.url));
  const sourceBytes = readFileSync(font.source);
  const dir = path.join(outputDir, font.id);
  mkdirSync(dir, { recursive: true });
  const files = [];
  for (const size of [12, 16, 24, 32]) {
    const file = `quoin-${font.id}-${size}.bbf`;
    const args = ['--make-bbf', font.source, '--out', path.join(dir, file), '--size', String(size), '--threshold', '96', '--version', '2'];
    for (const range of font.ranges) args.push('--range', range);
    execFileSync(cli, args, { stdio: 'inherit' });
    const bytes = readFileSync(path.join(dir, file));
    files.push({ file, size, bytes: bytes.length, sha256: hash(bytes) });
  }
  const licenseText = font.licensePath
    ? readFileSync(font.licensePath, 'utf8')
    : (await download(`https://raw.githubusercontent.com/notofonts/noto-cjk/${commit}/LICENSE`)).toString('utf8');
  writeFileSync(path.join(dir, 'OFL.txt'), licenseText);
  const manifest = {
    family: `Quoin ${font.id.toUpperCase()}`,
    source: { family: font.family, sha256: hash(sourceBytes), url: font.url ?? null, commit: font.url ? commit : null },
    license: font.license,
    keySpace: 'Unicode code points after BREW device encoding conversion',
    ranges: font.ranges,
    format: 'BBF v2',
    files,
  };
  writeFileSync(path.join(dir, 'manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`);
}
