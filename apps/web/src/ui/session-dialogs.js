import { useState } from "preact/hooks";
import { html, useT } from "./runtime.js";
import { formatError } from "./messages.js";
export function SaveRecoveryDialog({ message, onClose, onRetry, onExport }) {
  const T = useT();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(message);
  const run = async (action) => {
    setBusy(true);
    try { await action(); onClose(); }
    catch (error) { setError(formatError(error, T)); }
    finally { setBusy(false); }
  };
  return html`<div class="overlay">
    <div class="modal" role="dialog" aria-modal="true">
      <h2>${T("saveRecovery.title")}</h2>
      <p>${T("status.saveFailed", { msg: error })}</p>
      <div class="buttons">
        <button disabled=${busy} onClick=${() => run(onRetry)}>${T("saveRecovery.retry")}</button>
        <button disabled=${busy} onClick=${() => run(onExport)}>${T("saveRecovery.export")}</button>
        <button disabled=${busy} onClick=${onClose}>${T("saveRecovery.keep")}</button>
      </div>
    </div>
  </div>`;
}

export function UpdateToast({ onActivate }) {
  const T = useT();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const update = async () => {
    setBusy(true);
    try { await onActivate(); }
    catch (error) { setError(formatError(error, T)); setBusy(false); }
  };
  return html`<div class="update-toast" role="status">
    <span>${error || T("update.available")}</span>
    <button class="primary" disabled=${busy} onClick=${update}>${T("update.reload")}</button>
  </div>`;
}

