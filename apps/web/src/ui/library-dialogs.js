import { Icon } from "./icons.js";
import { useEffect, useRef, useState } from "preact/hooks";
import { html, useT } from "./runtime.js";

import { PLATFORM_OPTIONS, CARRIER_OPTIONS } from "./options.js";
import { formatBytes, formatWhen } from "./format.js";
export function AppSettingsDialog({ meta, overrides, onSave, onCancel, onControls }) {
  const T = useT();
  const fmtBytes = (bytes) => formatBytes(bytes, T);
  const fmtWhen = (at) => formatWhen(at, T);
  const [width, setWidth] = useState(String(overrides.width || meta.width || 240));
  const [height, setHeight] = useState(String(overrides.height || meta.height || 320));
  const [jit, setJit] = useState(overrides.jit || "default");
  const [platform, setPlatform] = useState(overrides.platform || "auto");
  const [carrier, setCarrier] = useState(overrides.carrier || "auto");
  const save = () => {
    const next = {};
    const w = Math.round(Number(width));
    const h = Math.round(Number(height));
    if (Number.isFinite(w) && w >= 40 && w <= 1024) next.width = w;
    if (Number.isFinite(h) && h >= 40 && h <= 1024) next.height = h;
    if (jit !== "default") next.jit = jit;
    if (platform !== "auto") next.platform = platform;
    if (carrier !== "auto") next.carrier = carrier;
    onSave(next);
  };
  return html`
    <div class="overlay" onClick=${(event) => event.target === event.currentTarget && onCancel()}>
      <div class="modal" role="dialog" aria-modal="true">
        <h2>${meta.module}</h2>
        <p class="hint">${T("appcfg.hint")}</p>
        <div class="row">
          <label style="flex:1">${T("appcfg.width")} <input type="number" min="40" max="1024" value=${width} onInput=${(event) => setWidth(event.target.value)} /></label>
          <label style="flex:1">${T("appcfg.height")} <input type="number" min="40" max="1024" value=${height} onInput=${(event) => setHeight(event.target.value)} /></label>
        </div>
        <div class="row">
          <label style="flex:1">${T("appcfg.jit")}
            <select value=${jit} onChange=${(event) => setJit(event.target.value)}>
              <option value="default">${T("appcfg.jitDefault")}</option>
              <option value="on">${T("appcfg.jitOn")}</option>
              <option value="off">${T("appcfg.jitOff")}</option>
            </select>
          </label>
        </div>
        <div class="row">
          <label style="flex:1">${T("appcfg.platform")}
            <select value=${platform} onChange=${(event) => setPlatform(event.target.value)}>
              <option value="auto">${T("appcfg.auto")}</option>
              ${PLATFORM_OPTIONS.map(
                (name) => html`<option value=${name}>${name}</option>`,
              )}
            </select>
          </label>
          <label style="flex:1">${T("appcfg.carrier")}
            <select value=${carrier} onChange=${(event) => setCarrier(event.target.value)}>
              <option value="auto">${T("appcfg.auto")}</option>
              ${CARRIER_OPTIONS.map(
                (name) => html`<option value=${name}>${name}</option>`,
              )}
            </select>
          </label>
        </div>
        <div class="buttons">
          <button onClick=${onControls}>${T("appcfg.controls")}</button>
          <button onClick=${() => onSave(null)}>${T("appcfg.reset")}</button>
          <button onClick=${onCancel}>${T("appcfg.cancel")}</button>
          <button class="primary" onClick=${save}>${T("appcfg.save")}</button>
        </div>
      </div>
    </div>
  `;
}

export function ImportChoiceDialog({ candidates, onPick, onCancel }) {
  const T = useT();
  const [selected, setSelected] = useState(() => new Set(candidates));
  const fmtBytes = (bytes) => formatBytes(bytes, T);
  const fmtWhen = (at) => formatWhen(at, T);
  return html`
    <div class="overlay" onClick=${(event) => event.target === event.currentTarget && onCancel()}>
      <div class="modal" role="dialog" aria-modal="true" style="max-height:88vh;overflow:auto">
        <h2>${T("import.multiple")}</h2>
        <p class="hint">${T("batch.hint")}</p>
        <label class="batch-check"><input type="checkbox" checked=${selected.size === candidates.length} onChange=${(event) => setSelected(event.target.checked ? new Set(candidates) : new Set())} />${T("batch.all")}</label>
        <div class="more-actions">
          ${candidates.map(
            (candidate) => html`<label class="batch-check"><input type="checkbox" checked=${selected.has(candidate)} onChange=${(event) => { const next = new Set(selected); event.target.checked ? next.add(candidate) : next.delete(candidate); setSelected(next); }} /><span><span class="more-title">${candidate.module}</span><span class="more-sub">${candidate.modulePath}</span></span></label>`,
          )}
        </div>
        <div class="buttons">
          <button onClick=${onCancel}>${T("import.cancel")}</button>
          <button class="primary" disabled=${!selected.size} onClick=${() => onPick(candidates.filter((candidate) => selected.has(candidate)))}>${T("batch.import", { count: selected.size })}</button>
        </div>
      </div>
    </div>
  `;
}

export function ImportDialog({ draft, onStart, onCancel }) {
  const T = useT();
  const [width, setWidth] = useState(String(draft.width || 240));
  const [height, setHeight] = useState(String(draft.height || 320));
  const [platform, setPlatform] = useState("auto");
  const [carrier, setCarrier] = useState("auto");
  const w = Math.round(Number(width));
  const h = Math.round(Number(height));
  const valid = Number.isFinite(w) && w >= 40 && w <= 1024 && Number.isFinite(h) && h >= 40 && h <= 1024;
  return html`<div class="overlay"><div class="modal import-modal" role="dialog" aria-modal="true">
    <div class="dialog-kicker">${T("studio.importStep")}</div><h2>${T("studio.importTitle")}</h2><p>${T("studio.importHint")}</p>
    <div class="import-summary"><span class="card-symbol"><${Icon} name="folder" size=${25} /></span><span><strong>${draft.module}</strong><small>${T("import.folder", { dir: draft.dir || ".", count: draft.fileCount ?? draft.files?.length ?? 0 })}</small></span><span class="import-check"><${Icon} name="check" size=${17} /></span></div>
    <div class="screen-setup"><div class="screen-mini" aria-hidden="true"><div style=${{ "aspect-ratio": valid ? `${w} / ${h}` : "3 / 4" }}><${Icon} name="screen" size=${22} /></div><span>${valid ? `${w} × ${h}` : "—"}</span></div><div class="screen-fields"><label>${T("appcfg.width")}<input type="number" min="40" max="1024" value=${width} onInput=${(e) => setWidth(e.target.value)} /></label><span>×</span><label>${T("appcfg.height")}<input type="number" min="40" max="1024" value=${height} onInput=${(e) => setHeight(e.target.value)} /></label></div></div>
    <div class="preset-heading">${T("studio.presets")}</div><div class="screen-presets">${[[176, 220], [240, 320], [320, 480]].map(([pw, ph]) => html`<button aria-pressed=${w === pw && h === ph} class=${w === pw && h === ph ? "active" : ""} onClick=${() => { setWidth(String(pw)); setHeight(String(ph)); }}>${pw} × ${ph}</button>`)}</div>
    <details class="import-advanced"><summary>${T("studio.advanced")}<${Icon} name="plus" size=${16} /></summary><div class="row"><label>${T("appcfg.platform")}<select value=${platform} onChange=${(e) => setPlatform(e.target.value)}><option value="auto">${T("appcfg.auto")}</option>${PLATFORM_OPTIONS.map((name) => html`<option value=${name}>${name}</option>`)}</select></label><label>${T("appcfg.carrier")}<select value=${carrier} onChange=${(e) => setCarrier(e.target.value)}><option value="auto">${T("appcfg.auto")}</option>${CARRIER_OPTIONS.map((name) => html`<option value=${name}>${name}</option>`)}</select></label></div></details>
    <div class="buttons"><button onClick=${onCancel}>${T("import.cancel")}</button><button class="primary" disabled=${!valid} onClick=${() => onStart({ width: w, height: h, platform, carrier })}>${T("import.start")}<${Icon} name="arrow" size=${17} /></button></div>
  </div></div>`;
}

export function TextInputDialog({ onSend, onClose }) {
  const T = useT();
  const fmtBytes = (bytes) => formatBytes(bytes, T);
  const fmtWhen = (at) => formatWhen(at, T);
  const [value, setValue] = useState("");
  const inputRef = useRef(null);

  useEffect(() => {
    if (inputRef.current) inputRef.current.focus();
  }, []);

  const submit = (event) => {
    event.preventDefault();
    if (!value) return;
    onSend(value);
    setValue("");
    onClose();
  };

  return html`
    <div class="overlay" onClick=${(event) => event.target === event.currentTarget && onClose()}>
      <form class="modal" role="dialog" aria-modal="true" onSubmit=${submit}>
        <h2>${T("text.title")}</h2>
        <p class="hint">${T("text.hint")}</p>
        <input
          ref=${inputRef}
          type="text"
          value=${value}
          autocomplete="off"
          autocapitalize="off"
          spellcheck="false"
          onInput=${(event) => setValue(event.target.value)}
          style="width:100%;margin:0.5rem 0"
        />
        <div class="buttons">
          <button type="button" onClick=${onClose}>${T("text.cancel")}</button>
          <button type="submit" class="primary" disabled=${!value}>${T("text.send")}</button>
        </div>
      </form>
    </div>
  `;
}

// Saves and deletion live in a dialog rather than a dropdown hanging off the card: the library
// scrolls, so anything absolutely positioned inside a card gets clipped at the viewport or the
// scroll container's edge. A dialog is never clipped and gives each action room for a subtitle
// that says what it does.
export function ManageDialog({ meta, onClose, onDownload, onImportSaves, onDeleteSaves, onDeleteGame, onInspect }) {
  const T = useT();
  const fmtBytes = (bytes) => formatBytes(bytes, T);
  const fmtWhen = (at) => formatWhen(at, T);
  const saved = meta.saveBytes > 0;
  const [details, setDetails] = useState(null);
  const [inspectError, setInspectError] = useState("");
  useEffect(() => {
    let active = true;
    const refresh = () => onInspect(meta.key).then((value) => { if (active) { setDetails(value); setInspectError(""); } }).catch((error) => { if (active) setInspectError(String(error.message || error)); });
    void refresh();
    const timer = setInterval(refresh, 2000);
    return () => { active = false; clearInterval(timer); };
  }, [meta.key]);
  const fileRef = useRef(null);
  return html`
    <div class="overlay" onClick=${(event) => event.target === event.currentTarget && onClose()}>
      <div class="modal" role="dialog" aria-modal="true">
        <h2>${meta.module}</h2>
        <p class="hint">
          ${meta.dir || "."} · ${meta.width}×${meta.height} · ${T("card.played", { when: fmtWhen(meta.playedAt) })}
        </p>
        <div class="more-actions">
          <button onClick=${onDownload}>
            <span class="more-title">${T("card.downloadSaves")}</span>
            <span class="more-sub">${saved ? fmtBytes(meta.saveBytes) : T("card.noSaves")}</span>
          </button>
          <button onClick=${() => fileRef.current && fileRef.current.click()}>
            <span class="more-title">${T("card.importSaves")}</span>
            <span class="more-sub">${T("card.importSavesHint")}</span>
          </button>
          <input
            ref=${fileRef}
            class="import-saves-input"
            type="file"
            accept=".zip,application/zip"
            style="display:none"
            onChange=${(event) => {
              const file = (event.target.files || [])[0];
              event.target.value = "";
              if (file) void onImportSaves(file);
            }}
          />
          <button disabled=${!saved} class="danger" onClick=${onDeleteSaves}>
            <span class="more-title">${T("card.deleteSaves")}</span>
            <span class="more-sub">${T("card.deleteSavesHint")}</span>
          </button>
          <button class="danger" onClick=${onDeleteGame}>
            <span class="more-title">${T("card.deleteGame")}</span>
            <span class="more-sub">${T("card.deleteGameHint")}</span>
          </button>
        </div>
        <section class="save-file-details"><h3>${T("saves.files")}</h3><p class="hint">${T("saves.sizeHint")}</p>${inspectError ? html`<p role="status">${inspectError}</p>` : details && html`<ul>${details.files.map((file) => html`<li><span>${file.name}</span><code>${file.bytes} B</code></li>`)}</ul><p class="hint">${T("saves.fileSummary", { count: details.files.length, bytes: details.files.reduce((sum, file) => sum + file.bytes, 0) })}</p>`}</section>
        <div class="buttons">
          <button onClick=${onClose}>${T("card.close")}</button>
        </div>
      </div>
    </div>
  `;
}

