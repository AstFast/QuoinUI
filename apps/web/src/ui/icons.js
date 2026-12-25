import { html } from "./runtime.js";
const paths = {
  library: "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z",
  settings: "M4 7h9m4 0h3M4 17h3m4 0h9M13 4v6M7 14v6",
  info: "M12 16v-4m0-4h.01",
  plus: "M12 5v14M5 12h14",
  arrow: "M4 12h15m-6-6 6 6-6 6",
  back: "M20 12H5m6-6-6 6 6 6",
  search: "m21 21-5-5M18 10a8 8 0 1 1-16 0 8 8 0 0 1 16 0",
  folder: "M3 7V5a2 2 0 0 1 2-2h5l3 3h6a2 2 0 0 1 2 2v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z",
  save: "M4 3h13l4 4v14H3V3h1m3 0v6h10V3M7 21v-8h10v8",
  clock: "M12 7v5l3 2",
  gamepad: "M8 8h8c3 0 4 3 5 8 1 5-3 5-5 1H8c-2 4-6 4-5-1 1-5 2-8 5-8ZM7 11v5M4.5 13.5h5M16 12h.01M18 15h.01",
  shield: "m12 3 8 3v6c0 5-8 9-8 9s-8-4-8-9V6l8-3Zm-4 9 3 3 5-6",
  cloud: "M7 18H6a4 4 0 0 1-1-8 7 7 0 0 1 13-2 5 5 0 0 1 0 10h-1m-5-7v10m-4-4 4 4 4-4",
  more: "M5 12h.01M12 12h.01M19 12h.01",
  play: "m9 5 11 7-11 7V5Z",
  pause: "M8 5v14M16 5v14",
  expand: "M8 3H3v5m13-5h5v5M3 16v5h5m13-5v5h-5",
  rotate: "M20 8V3m0 5h-5m5 0a9 9 0 1 0 1 6",
  text: "M4 5h16M12 5v15M8 20h8",
  check: "m5 12 4 4L19 6",
  sound: "m11 5-6 4H2v6h3l6 4V5Zm4 3a6 6 0 0 1 0 8m3-11a10 10 0 0 1 0 14",
  screen: "M3 4h18v13H3V4Zm9 13v4m-5 0h10",
  globe: "M3 12h18M12 3a19 19 0 0 1 0 18 19 19 0 0 1 0-18",
  bolt: "m13 2-9 12h7l-1 8L21 9h-8l0-7Z",
  list: "M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01",
  close: "m6 6 12 12M6 18 18 6",
  keyboard: "M2 5h20v14H2V5Zm4 4h.01M10 9h.01M14 9h.01M18 9h.01M6 13h.01M10 13h8M7 16h10",
};
export function Icon({ name, size = 20, className = "" }) {
  return html`<svg class=${`ui-icon ${className}`} width=${size} height=${size} viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">
    ${["info", "clock", "globe"].includes(name) && html`<circle cx="12" cy="12" r="9" />`}
    <path d=${paths[name] || paths.library} />
  </svg>`;
}
export function BrandMark({ size = 32 }) {
  return html`<img class="quoin-icon" src="./icon.png" width=${size} height=${size} alt="" aria-hidden="true" />`;
}
