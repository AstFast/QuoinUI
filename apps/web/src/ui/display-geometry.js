export function normalizeRotation(value) {
  const degrees = Number(value);
  return Number.isFinite(degrees) ? Math.floor(((degrees % 360) + 360) % 360 / 90) * 90 : 0;
}

export function fitDisplay(width, height, availableWidth, availableHeight, rotation, integer) {
  const quarter = normalizeRotation(rotation) % 180 !== 0;
  let scale = Math.min(availableWidth / (quarter ? height : width), availableHeight / (quarter ? width : height));
  if (!Number.isFinite(scale) || scale <= 0) return null;
  if (integer && scale >= 2) scale = Math.floor(scale);
  const canvasWidth = Math.max(1, Math.floor(width * scale));
  const canvasHeight = Math.max(1, Math.floor(height * scale));
  return { canvasWidth, canvasHeight, width: quarter ? canvasHeight : canvasWidth, height: quarter ? canvasWidth : canvasHeight };
}

// CSS rotates clockwise around the canvas centre. Its bounding box has the rotated dimensions.
export function guestPoint(clientX, clientY, rect, width, height, rotation) {
  const u = (clientX - rect.left) / rect.width;
  const v = (clientY - rect.top) / rect.height;
  const [x, y] = normalizeRotation(rotation) === 90 ? [v, 1 - u]
    : normalizeRotation(rotation) === 180 ? [1 - u, 1 - v]
    : normalizeRotation(rotation) === 270 ? [1 - v, u] : [u, v];
  return { x: Math.max(0, Math.min(width - 1, Math.round(x * width))), y: Math.max(0, Math.min(height - 1, Math.round(y * height))) };
}
