import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const ui = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const core = path.resolve(ui, '../QuoinHLE');
function visit(dir) {
  for (const entry of fs.readdirSync(dir, {withFileTypes:true})) {
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) visit(file);
    else if (/\.(rs|toml)$/.test(entry.name)) {
      const source = fs.readFileSync(file,'utf8');
      assert(!/assets[\\/]fonts|quoin_regional_fonts|stage_regional_fonts|include_bytes!.*\.(bbf|ttf|otf|ttc|woff)/.test(source), `Core font resource coupling: ${file}`);
    }
  }
}
visit(path.join(core,'src'));
for (const file of ['build.rs','Cargo.toml']) {
  const source = fs.readFileSync(path.join(core,file),'utf8').replace(/^\s*(?:#|\/\/).*$/gm, '');
  assert(!/QuoinUI|quoin-ui-fonts|assets[\\/]fonts|quoin_regional_fonts|stage_regional_fonts/.test(source),file);
}
assert(!fs.existsSync(path.join(core,'assets/fonts')), 'Font assets must not live in the core');
for (const locale of ['en','zh','ja','ko']) for (const size of [12,16,24,32]) {
  assert(fs.existsSync(path.join(ui,`assets/fonts/quoin/${locale}/quoin-${locale}-${size}.bbf`)));
}
console.log('Font boundary verified: core has code only; font assets and provider belong to QuoinUI.');
