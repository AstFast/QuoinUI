
import { html, useT } from "./runtime.js";
import { NUMPAD_SLOTS, defaultPadMap, defaultPadPos } from "../controls.js";
export function Pad({ down, onDown, map, pos }) {
  const T = useT();
  const codes = map || defaultPadMap();
  const at = pos || defaultPadPos();
  const button = (code, label, className) =>
    html`<button
      class=${`${className || ""} ${down.has(code) ? "pressed" : ""}`}
      aria-label=${T(`pad.${className}`)}
      data-code=${code}
      onPointerDown=${(event) => onDown(event, code)}
      onContextMenu=${(event) => event.preventDefault()}
    >${label}</button>`;
  return html`
    <div class="pad">
      <div
        class="cluster dpad"
        style=${{ left: `${at.dpad.x * 100}%`, bottom: `${at.dpad.y * 100}%` }}
      >
        <span class="hub" aria-hidden="true"></span>
        ${button(codes.up, "▲", "up")} ${button(codes.left, "◀", "left")}
        ${button(codes.right, "▶", "right")} ${button(codes.down, "▼", "down")}
      </div>
      <div
        class="cluster actions"
        style=${{ right: `${at.actions.x * 100}%`, bottom: `${at.actions.y * 100}%` }}
      >
        ${button(codes.soft1, "1", "soft1")} ${button(codes.soft2, "2", "soft2")}
        ${button(codes.ok, "OK", "ok")} ${button(codes.back, "B", "back")}
      </div>
    </div>
  `;
}

/**
 * The phone-style keypad panel. It sits below the picture instead of over it: soft keys on the
 * top row, the D-pad (with OK in the middle) and clear underneath on the left half, and the
 * 3x4 numeric keypad on the right. The core keys follow `map` (padMap); the digits, * and # are
 * fixed to their own AVK codes. The panel is sized from `--pad-scale` and faded by
 * `--pad-opacity`, both set on the stage wrapper.
 */
export function Keypad({ down, onDown, map }) {
  const T = useT();
  const codes = map || defaultPadMap();
  const key = (code, label, className, title) =>
    html`<button
      class=${`${className || ""} ${down.has(code) ? "pressed" : ""}`}
      aria-label=${title || label}
      data-code=${code}
      onPointerDown=${(event) => onDown(event, code)}
      onContextMenu=${(event) => event.preventDefault()}
    >${label}</button>`;
  return html`
    <div class="keypad">
      ${key(codes.soft1, T("keypad.soft1"), "kp-soft kp-soft1 soft1", T("pad.soft1"))}
      ${key(codes.soft2, T("keypad.soft2"), "kp-soft kp-soft2 soft2", T("pad.soft2"))}
      ${key(codes.up, "▲", "kp-dir kp-up up", T("pad.up"))}
      ${key(codes.left, "◀", "kp-dir kp-left left", T("pad.left"))}
      ${key(codes.ok, T("keypad.ok"), "kp-ok ok", T("pad.ok"))}
      ${key(codes.right, "▶", "kp-dir kp-right right", T("pad.right"))}
      ${key(codes.down, "▼", "kp-dir kp-down down", T("pad.down"))}
      ${key(codes.back, T("keypad.clear"), "kp-clear back", T("pad.back"))}
      ${NUMPAD_SLOTS.map((slot) =>
        key(codes[slot.id], slot.label, `kp-num kp-${slot.id} ${slot.id}`, slot.label),
      )}
    </div>
  `;
}

export function Hud({ stats }) {
  const T = useT();
  const lines = [
    `fps   ${stats.fps ? stats.fps.toFixed(1) : "—"}`,
    `ring  ${stats.depthMs === null ? "n/a" : `${stats.depthMs.toFixed(0)} ms`}`,
    `gap   ${stats.underruns === null ? "n/a" : stats.underruns}`,
    `av    ${stats.latency ? `${stats.latency.toFixed(0)} ms` : "off"}`,
    `audio ${stats.audio}`,
    `jit   ${stats.jit ? "on" : "off"}`,
    `iso   ${stats.isolated ? "yes" : "no"}`,
    `size  ${stats.size ? stats.size.join("×") : "—"}`,
  ];
  return html`<div class="hud">${lines.join("\n")}</div>`;
}

