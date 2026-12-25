import { ACTIONS } from "../controls.js";
import { html, useT } from "./runtime.js";

export function pressedKeyLabels(codes) {
  const symbols = { up:"↑", down:"↓", left:"←", right:"→", soft1:"L", soft2:"R", ok:"OK", back:"CLR", star:"*", pound:"#" };
  return Array.from(codes, (code) => {
    const action = ACTIONS.find((entry) => entry.code === code);
    return action ? symbols[action.id] || action.label : `0x${Number(code).toString(16).toUpperCase()}`;
  });
}

export function PressedKeys({ down }) {
  const T = useT();
  const labels = pressedKeyLabels(down);
  return html`<div class="pressed-keys" aria-label=${T("input.monitor")}>${labels.length ? labels.map((label) => html`<kbd key=${label}>${label}</kbd>`) : T("input.idle")}</div>`;
}
