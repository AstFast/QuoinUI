import test from 'node:test';
import assert from 'node:assert/strict';
import { LANGS, MESSAGES, resolveLang, makeT } from '../src/i18n.js';

test('all four interface languages have complete matching placeholder sets', () => {
  const keys = Object.keys(MESSAGES.en).sort();
  assert.deepEqual(LANGS.map(l => l.id).sort(), ['en','ja','ko','zh-CN']);
  for (const lang of LANGS.map(l => l.id)) {
    assert.deepEqual(Object.keys(MESSAGES[lang]).sort(), keys, lang);
    for (const key of keys) {
      const value = MESSAGES[lang][key];
      assert.equal(typeof value, 'string', `${lang}:${key}`);
      assert.ok(value.length, `${lang}:${key}`);
      assert.deepEqual([...value.matchAll(/\{\w+\}/g)].map(m => m[0]).sort(), [...MESSAGES.en[key].matchAll(/\{\w+\}/g)].map(m => m[0]).sort(), `${lang}:${key}`);
    }
  }
});
test('regional language preferences resolve to supported languages', () => {
  for (const [pref, expected] of [['ja-JP','ja'], ['ko_KR','ko'], ['en-GB','en'], ['zh-TW','zh-CN']]) assert.equal(resolveLang(pref), expected);
  assert.equal(makeT('ja')('bulk.count', {count:3}), '3 件選択中');
  assert.equal(makeT('ko')('manager.launchNamed', {name:'Example'}), 'Example 실행');
  assert.equal(makeT('en')('unknown.message'), 'unknown.message');
});
