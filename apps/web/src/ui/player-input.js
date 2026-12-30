import { normalizeRotation } from './display-geometry.js';

// Invert clockwise display rotation for screen-relative directional AVKs only.
export function rotatedKey(code, rotation) {
  const directions = [0xe031, 0xe034, 0xe032, 0xe033]; // up, right, down, left
  const index = directions.indexOf(code);
  return index < 0 ? code : directions[(index - normalizeRotation(rotation) / 90 + 4) % 4];
}
export function rotatedPadMap(map, rotation) {
  return Object.fromEntries(Object.entries(map).map(([slot, code]) => [slot, rotatedKey(code, rotation)]));
}
export function blocksGameKey(target, key) {
  if (!target) return false;
  if (target.isContentEditable || /^(INPUT|SELECT|TEXTAREA|OPTION)$/.test(target.tagName)) return true;
  if (target.closest?.("input, select, textarea, [contenteditable]")) return true;
  if (!target.closest?.("button, a, [role='button']")) return false;
  // Preserve native button activation; allow gameplay after clicking rotate/resume.
  return !target.closest?.('.player-bar, .fullscreen-actions, .pad, .keypad, .player-bar-reveal')
    || ['Enter', ' ', 'Spacebar'].includes(key);
}

export function releasePadPointer(pointers, id, release) {
  const entry = pointers.get(id);
  if (!entry) return;
  pointers.delete(id);
  if (entry.code != null) release(entry.code);
}
export function clearPadPointers(pointers, release) {
  for (const id of Array.from(pointers.keys())) releasePadPointer(pointers, id, release);
}
export function upwardSwipe(start, point) {
  if (!start || start.id !== point.pointerId) return false;
  const dy = point.clientY - start.y, dx = point.clientX - start.x;
  return dy <= -24 && -dy > Math.abs(dx);
}

// Shared by polling and direct entry points: clearing a hold alone must not let a poll reacquire it.
export function gameInputAllowed({running,view,paused,modal,hidden,focused}) {
  return !!running && view === 'play' && !paused && !modal && !hidden && focused !== false;
}
