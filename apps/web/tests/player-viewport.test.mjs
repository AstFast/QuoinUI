import test from 'node:test';
import assert from 'node:assert/strict';
import { lockPlayerViewport } from '../src/ui/player-viewport.js';

test('entering a game resets library scroll immediately and releases the scroll lock on exit', () => {
  const classes = new Set();
  const document = { documentElement: { classList: { add: c => classes.add(c), remove: c => classes.delete(c) } } };
  const calls = [];
  const window = { scrollTo: options => calls.push(options) };
  const exit = lockPlayerViewport(window, document);
  assert.deepEqual(calls, [{ left: 0, top: 0, behavior: 'instant' }]);
  assert.ok(classes.has('quoin-player-active'));
  exit();
  assert.equal(classes.size, 0);
});
