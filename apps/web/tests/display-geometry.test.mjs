import assert from 'node:assert/strict';
import test from 'node:test';
import { fitDisplay, guestPoint, normalizeRotation } from '../src/ui/display-geometry.js';

test('rotation wraps in clockwise quarter turns like the desktop', () => {
  assert.deepEqual([undefined, NaN, 0, 90, 180, 270, 360, -90, 135].map(normalizeRotation), [0, 0, 0, 90, 180, 270, 0, 270, 90]);
});

test('a rotated portrait game fits a landscape stage using its visible dimensions', () => {
  const portrait = fitDisplay(240, 400, 800, 480, 0, false);
  const landscape = fitDisplay(240, 400, 800, 480, 90, true);
  assert.deepEqual(portrait, { canvasWidth: 288, canvasHeight: 480, width: 288, height: 480 });
  assert.deepEqual(landscape, { canvasWidth: 480, canvasHeight: 800, width: 800, height: 480 });
  assert.deepEqual(fitDisplay(240, 400, 800, 480, 270, true), landscape);
  assert.deepEqual(fitDisplay(240, 400, 800, 480, 180, false), portrait);
  assert.equal(fitDisplay(240, 400, 0, 0, 90, true), null);
});

test('small phone stages shrink both orientations without clipping and preserve integer zoom', () => {
  for (const rotation of [0, 90, 180, 270]) {
    const size = fitDisplay(480, 854, 310, 200, rotation, true);
    assert.ok(size.width <= 310 && size.height <= 200);
  }
  assert.equal(fitDisplay(240, 400, 1000, 1000, 90, true).canvasWidth, 480);
});

test('touches map back to the same guest point in all four orientations', () => {
  const rect = { left: 40, top: 60, width: 800, height: 480 };
  // Original point (60,100), one quarter across and down a 240x400 image.
  for (const [rotation, u, v] of [[0,.25,.25], [90,.75,.25], [180,.75,.75], [270,.25,.75]]) {
    assert.deepEqual(guestPoint(rect.left + u * rect.width, rect.top + v * rect.height, rect, 240, 400, rotation), { x:60, y:100 });
  }
});

test('captured drags outside rotated canvas edges stay within guest pixel bounds', () => {
  const rect = { left:10, top:20, width:400, height:240 };
  assert.deepEqual(guestPoint(10,20,rect,240,400,90),{x:0,y:399});
  assert.deepEqual(guestPoint(410,260,rect,240,400,90),{x:239,y:0});
  assert.deepEqual(guestPoint(-100,999,rect,240,400,270),{x:0,y:0});
});
