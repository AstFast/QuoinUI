import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeAppearance } from '../src/ui/appearance.js';
test('appearance rejects unknown themes, CSS injection and string booleans', () => {
  assert.deepEqual(normalizeAppearance({theme:'unknown',decoration:'url(x)',accent:'red;display:none',motion:'false',intensity:500}), {theme:'modern',decoration:'auto',accent:'',motion:false,intensity:100});
});
test('appearance round trips supported preferences', () => {
  const saved={theme:'christmas',decoration:'snow',accent:'#df8291',motion:true,intensity:47};
  assert.deepEqual(normalizeAppearance(JSON.parse(JSON.stringify(saved))),saved);
});
