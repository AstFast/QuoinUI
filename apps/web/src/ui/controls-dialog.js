import { useEffect, useRef, useState } from "preact/hooks";
import { html, useT } from "./runtime.js";
import { ACTIONS, NUMPAD_SLOTS, PAD_SLOTS, defaultKeymap, defaultPadMap, defaultPadPos, formatBinding, modifierNames, normalizeKeymap, normalizePadMap, normalizePadPos } from "../controls.js";
export function ControlsDialog({ settings, onChange, onClose, onInherit }) {
  const T = useT();
  const [capture, setCapture] = useState(null);
  const [capturePhysical, setCapturePhysical] = useState(false);
  const keymap = normalizeKeymap(settings.keymap);
  const padMap = normalizePadMap(settings.padMap);
  const padPos = normalizePadPos(settings.padPos);
  const previewRef = useRef(null);
  const duplicateBindings = [];
  {
    const owners = new Map();
    for (const action of ACTIONS) {
      for (const binding of keymap[action.id] || []) {
        const prior = owners.get(binding);
        if (prior != null && prior !== action.id && !duplicateBindings.includes(binding)) {
          duplicateBindings.push(binding);
        } else if (prior == null) {
          owners.set(binding, action.id);
        }
      }
    }
  }

  useEffect(() => {
    if (!capture) return;
    const onKey = (event) => {
      event.preventDefault();
      event.stopImmediatePropagation();
      if (event.isComposing) return;
      // Modifier-only presses are not useful bindings; keep waiting for the real key.
      if (["Shift", "Control", "Alt", "Meta", "AltGraph", "CapsLock", "Fn", "OS"].includes(event.key)) {
        return;
      }
      if (event.metaKey) return;
      // `event.key` is the character to show the player; an IME or a dead key can take it away,
      // in which case the physical code is the only stable name the event still carries. The
      // checkbox lets the player deliberately record the physical position instead.
      let key;
      if (capturePhysical) {
        if (!event.code) return;
        key = `code:${event.code}`;
      } else {
        const raw = event.key;
        key = raw && raw !== "Unidentified" && raw !== "Process" && raw !== "Dead" ? raw : "";
        if (!key) {
          if (!event.code) return;
          key = `code:${event.code}`;
        }
        if (/^[a-zA-Z]$/.test(key)) key = key.toLowerCase();
      }
      if (!key) return;
      key = formatBinding(modifierNames(event), key);
      const next = {};
      for (const action of ACTIONS) {
        next[action.id] = (keymap[action.id] || []).filter((existing) => existing !== key);
      }
      next[capture] = [...new Set([...next[capture], key])];
      onChange({ ...settings, keymap: next });
      setCapture(null);
    };
    addEventListener("keydown", onKey, true);
    return () => removeEventListener("keydown", onKey, true);
  }, [capture, capturePhysical, settings, onChange, keymap]);

  const removeKey = (actionId, key) => {
    onChange({
      ...settings,
      keymap: { ...keymap, [actionId]: keymap[actionId].filter((existing) => existing !== key) },
    });
  };

  const dragPad = (slot) => (event) => {
    const box = previewRef.current;
    if (!box) return;
    event.preventDefault();
    event.currentTarget.setPointerCapture(event.pointerId);
    const rect = box.getBoundingClientRect();
    const move = (moved) => {
      const fx = Math.min(0.9, Math.max(0, (moved.clientX - rect.left) / rect.width));
      const fy = Math.min(0.9, Math.max(0, 1 - (moved.clientY - rect.top) / rect.height));
      const x = slot === "dpad" ? fx : 1 - fx;
      onChange({
        ...settings,
        padPos: { ...padPos, [slot]: { x: +x.toFixed(3), y: +fy.toFixed(3) } },
      });
    };
    const up = () => {
      removeEventListener("pointermove", move);
      removeEventListener("pointerup", up);
      removeEventListener("pointercancel", up);
    };
    addEventListener("pointermove", move);
    addEventListener("pointerup", up);
    addEventListener("pointercancel", up);
  };

  return html`
    <div class="overlay" onClick=${(event) => event.target === event.currentTarget && onClose()}>
      <div class="modal" role="dialog" aria-modal="true" style="width:min(560px, 94vw);max-height:88vh;overflow:auto">
        <h2>${T("controls.title")}</h2>
        <h3 style="font-size:0.9rem;margin:0.6rem 0 0.2rem">
          ${T("controls.keyboard")}
          <label style="font-size:11px;font-weight:400;margin-left:0.6rem;white-space:nowrap">
            <input
              type="checkbox"
              checked=${capturePhysical}
              onChange=${(event) => setCapturePhysical(event.target.checked)}
            />
            ${T("controls.physical")}
          </label>
        </h3>
        ${duplicateBindings.length > 0 &&
        html`<p class="hint" style="color:var(--warn);font-size:11px;margin:0 0 0.3rem">
          ${T("controls.duplicates", { keys: duplicateBindings.join(", ") })}
        </p>`}
        ${ACTIONS.map(
          (action) => html`
            <div class="control-row">
              <span class="control-name">${T(`action.${action.id}`)}</span>
              <span class="control-keys">
                ${(keymap[action.id] || []).map(
                  (key) => html`<span class="kbd"
                    >${key === " " ? T("controls.space") : key}<button
                        class="kbd-x"
                          aria-label=${T("controls.remove")}
                        title=${T("controls.remove")}
                        onClick=${() => removeKey(action.id, key)}
                      >
                        ×
                      </button></span>`,
                )}
                <button
                  class="kbd-add"
                  onClick=${() => setCapture(capture === action.id ? null : action.id)}
                >
                  ${capture === action.id ? T("controls.capture") : T("controls.addKey")}
                </button>
                ${capture === action.id &&
                html`<button class="kbd-add" onClick=${() => setCapture(null)}>
                  ${T("controls.cancelCapture")}
                </button>`}
              </span>
            </div>
          `,
        )}
        <h3 style="font-size:0.9rem;margin:0.8rem 0 0.2rem">${T("controls.padButtons")}</h3>
        <div class="pad-map-grid">
          ${PAD_SLOTS.map(
            (slot) => html`
              <label class="pad-map-row">
                <span>${T(`pad.${slot.id}`)}</span>
                <select
                  value=${padMap[slot.id]}
                  onChange=${(event) =>
                    onChange({
                      ...settings,
                      padMap: { ...padMap, [slot.id]: Number(event.target.value) },
                    })}
                >
                  ${ACTIONS.map((a) => html`<option value=${a.code}>${T(`action.${a.id}`)}</option>`)}
                </select>
              </label>
            `,
          )}
          ${NUMPAD_SLOTS.map(
            (slot) => html`
              <label class="pad-map-row">
                <span>${slot.label}</span>
                <select
                  value=${padMap[slot.id]}
                  onChange=${(event) =>
                    onChange({
                      ...settings,
                      padMap: { ...padMap, [slot.id]: Number(event.target.value) },
                    })}
                >
                  ${ACTIONS.map((a) => html`<option value=${a.code}>${T(`action.${a.id}`)}</option>`)}
                </select>
              </label>
            `,
          )}
        </div>
        <h3 style="font-size:0.9rem;margin:0.8rem 0 0.2rem">${T("controls.padPos")}</h3>
        <p class="hint" style="color:var(--muted);font-size:11px;margin:0">
          ${T("controls.padPosHint")}
        </p>
        <div class="pad-preview" ref=${previewRef}>
          <div
            class="knob dpad-knob"
            style=${{ left: `${padPos.dpad.x * 100}%`, bottom: `${padPos.dpad.y * 100}%` }}
            onPointerDown=${dragPad("dpad")}
          >
            ${T("controls.knobDpad")}
          </div>
          <div
            class="knob actions-knob"
            style=${{ right: `${padPos.actions.x * 100}%`, bottom: `${padPos.actions.y * 100}%` }}
            onPointerDown=${dragPad("actions")}
          >
            ${T("controls.knobActions")}
          </div>
        </div>
        <div class="buttons" style="display:flex;justify-content:space-between;margin-top:0.8rem">
          <span style="display:flex;gap:0.4rem;flex-wrap:wrap">
            ${onInherit &&
            html`<button onClick=${onInherit}>${T("controls.inheritGlobal")}</button>`}
            <button onClick=${() => onChange({ ...settings, padPos: defaultPadPos() })}>
              ${T("controls.resetPos")}
            </button>
            <button
              onClick=${() =>
                onChange({
                  ...settings,
                  keymap: defaultKeymap(),
                  padMap: defaultPadMap(),
                  padPos: defaultPadPos(),
                })}
            >
              ${T("controls.resetMappings")}
            </button>
          </span>
          <button onClick=${onClose}>${T("controls.done")}</button>
        </div>
      </div>
    </div>
  `;
}

