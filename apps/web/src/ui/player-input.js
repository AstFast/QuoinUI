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
