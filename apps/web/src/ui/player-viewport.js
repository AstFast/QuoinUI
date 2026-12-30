// Library scroll and focus restoration must not move the game outside the viewport.
export function lockPlayerViewport(window, document) {
  const root = document.documentElement;
  root.classList.add('quoin-player-active');
  window.scrollTo({ left: 0, top: 0, behavior: 'instant' });
  return () => root.classList.remove('quoin-player-active');
}
