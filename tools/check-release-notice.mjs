import fs from 'node:fs';
import { parseNotice } from '../shared/release-notice.mjs';
const text = fs.readFileSync(new URL('../assets/release-notice.json', import.meta.url), 'utf8');
const version = JSON.parse(fs.readFileSync(new URL('../apps/web/package.json', import.meta.url), 'utf8')).version;
if (text.trim() === '') {
  console.log('No release notice configured; automatic popups are disabled.');
  process.exit(0);
}
for (const platform of ['web', 'qt']) {
  if (!parseNotice(text, version, platform)) throw new Error(`Invalid release notice for ${platform}/${version}`);
}
console.log(`Release notice validated for ${version}.`);
