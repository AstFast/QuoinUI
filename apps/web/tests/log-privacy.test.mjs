import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createLogFilter, logBytes, MAX_LOG_LINE} from '../src/shared/log-privacy.js';

const cases = JSON.parse(readFileSync(new URL('../../../shared/privacy-cases.json', import.meta.url)));
for (const item of cases) test(`shared privacy: ${item.name}`, () => {
  const clean = createLogFilter().redact(item.input);
  for (const text of item.keep) assert(clean.includes(text), `missing ${text}: ${clean}`);
  for (const text of item.hide) assert(!clean.includes(text), `leaked ${text}: ${clean}`);
});
test('resource aliases are distinct, repeatable, idempotent and resettable', () => {
  const filter = createLogFilter();
  const a = filter.redact('a.mod');
  assert.equal(filter.redact('a.mod'), a);
  assert.notEqual(filter.redact('b.mod'), a);
  assert.equal(filter.redact(a), a);
  for (let i = 0; i < 1000; i++) filter.redact(`${i}.mod`);
  assert(filter.redact('new.mod').includes('#overflow'));
  filter.clear(); assert.equal(filter.redact('b.mod'), a);
});
test('UTF-8 truncation preserves fault tail after removing secrets', () => {
  const filter = createLogFilter();
  const clean = filter.redact('字'.repeat(20000) + ' password=private\nfailed_hle=IFile_Read pc=0x10001234');
  assert(logBytes(clean) <= MAX_LOG_LINE);
  assert(clean.includes('[truncated]') && !clean.includes('\ufffd') && !clean.includes('private'));
  assert(clean.endsWith('failed_hle=IFile_Read pc=0x10001234'));
  assert(filter.redact('x'.repeat(1024*1024+1)).includes('[input truncated]'));
});
