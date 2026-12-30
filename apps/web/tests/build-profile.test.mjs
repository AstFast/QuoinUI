import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';

function wasmCommand(flags) {
  // Stop at the actual compiler invocation, before it can write build artifacts.
  const script = `
    import childProcess from 'node:child_process';
    import { syncBuiltinESMExports } from 'node:module';
    childProcess.spawnSync = (command, args) => {
      process.stdout.write(JSON.stringify({ command, args }));
      return { status: 23 };
    };
    syncBuiltinESMExports();
    process.argv.push('--wasm-only', ...${JSON.stringify(flags)});
    await import(${JSON.stringify(new URL('../build/build.mjs', import.meta.url).href)});
  `;
  const result = spawnSync(process.execPath, ['--input-type=module', '-e', script], { encoding: 'utf8' });
  assert.equal(result.status, 23, result.stderr);
  return JSON.parse(result.stdout);
}

test('debug Web builds pass the dev profile to the wasm compiler', () => {
  const { command, args } = wasmCommand(['--debug']);
  assert.match(command, /wasm-pack/);
  assert(args.includes('--dev'));
  assert(args.includes('--locked'));
  assert(!args.includes('--release'));
});

test('normal Web builds retain the release compiler default', () => {
  assert(!wasmCommand([]).args.includes('--dev'));
});
