import { RuntimeLog } from './runtime-log.js';
import { ResetSettings } from './appearance.js';
import { useState } from "preact/hooks";
import { html, useT } from "./runtime.js";
import { Icon, BrandMark } from "./icons.js";
import { LANGS } from "../i18n.js";

function SettingsCard({ icon, title, hint, children, className = "" }) {
  return html`<section class=${`settings-card ${className}`}><div class="settings-card-heading"><span class="card-symbol"><${Icon} name=${icon} size=${21} /></span><div><h2>${title}</h2><p>${hint}</p></div></div><div class="settings-card-body">${children}</div></section>`;
}
function SwitchRow({ label, hint, checked, onChange }) {
  return html`<label class="setting-row"><span class="setting-description"><strong>${label}</strong>${hint && html`<small>${hint}</small>`}</span><input class="toggle" type="checkbox" checked=${checked} onChange=${(event) => onChange(event.target.checked)} /></label>`;
}
function ChoiceRow({ label, hint, value, onChange, children, className = "" }) {
  return html`<label class="setting-row"><span class="setting-description"><strong>${label}</strong>${hint && html`<small>${hint}</small>`}</span><select class=${className} value=${value} onChange=${(event) => onChange(event.target.value)}>${children}</select></label>`;
}
export function SettingsScreen({ settings, gamepads, onChange, onControls, onFonts, onAbout }) {
  const T = useT();
  const [tab, setTab] = useState("experience");
  const set = (patch) => onChange({ ...settings, ...patch });
  const categories = [["experience", "sound", T("studio.experience")], ["controls", "gamepad", T("studio.controls")], ["personalise", "settings", T("studio.personalise")]];
  const padList = gamepads || [];
  const selectedPadMissing = settings.gamepadIndex && settings.gamepadIndex !== "auto" && !padList.some((pad) => String(pad.index) === settings.gamepadIndex) ? settings.gamepadIndex : null;
  const tabKey = (event, index) => {
    let next = index;
    if (event.key === "ArrowRight") next = (index + 1) % categories.length;
    else if (event.key === "ArrowLeft") next = (index + categories.length - 1) % categories.length;
    else if (event.key === "Home") next = 0;
    else if (event.key === "End") next = categories.length - 1;
    else return;
    event.preventDefault();
    setTab(categories[next][0]);
    requestAnimationFrame(() => document.getElementById(`settings-tab-${categories[next][0]}`)?.focus());
  };
  return html`<section class="settings-page">
    <div class="page-heading"><div><div class="eyebrow">EMULATOR CONFIGURATION</div><h1>${T("studio.settingsTitle")}</h1><p>${T("studio.settingsSubtitle")}</p></div><span class="saved-indicator"><${Icon} name="check" size=${15} />${T("studio.autoSaved")}</span></div>
    <div class="settings-tabs" role="tablist" aria-label=${T("studio.settingsTabs")}>${categories.map(([id, icon, label], index) => html`<button id=${`settings-tab-${id}`} role="tab" aria-selected=${tab === id} aria-controls=${`settings-panel-${id}`} tabindex=${tab === id ? 0 : -1} class=${tab === id ? "active" : ""} onClick=${() => setTab(id)} onKeyDown=${(event) => tabKey(event, index)}><${Icon} name=${icon} size=${18} />${label}</button>`)}</div>
    <div class="settings-grid" role="tabpanel" id=${`settings-panel-${tab}`} aria-labelledby=${`settings-tab-${tab}`}>
      ${tab === "experience" && html`
        <${SettingsCard} icon="sound" title=${T("settings.audio")} hint=${T("studio.soundHint")}>
          <label class="volume-field"><span><strong>${T("settings.volume")}</strong><output>${settings.volume}<small>%</small></output></span><input type="range" aria-label=${T("settings.volume")} min="0" max="100" value=${settings.volume} style=${{ "--range": `${settings.volume}%` }} onInput=${(event) => set({ volume: Number(event.target.value) })} /></label>
          <${SwitchRow} label=${T("settings.mute")} checked=${settings.muted} onChange=${(muted) => set({ muted })} />
          <${SwitchRow} label=${T("settings.sync")} hint=${T("settings.syncHint")} checked=${settings.sync} onChange=${(sync) => set({ sync })} />
        <//>
        <${SettingsCard} icon="screen" title=${T("settings.display")} hint=${T("studio.displayHint")}>
          <${SwitchRow} label=${T("settings.integer")} checked=${settings.integer} onChange=${(integer) => set({ integer })} />
          <${ChoiceRow} label=${T("settings.rotation")} value=${String(settings.rotation || 0)} onChange=${(rotation) => set({ rotation: Number(rotation) })}>${[0, 90, 180, 270].map(angle => html`<option value=${String(angle)}>${angle}°</option>`)}<//>
          <${SwitchRow} label=${T("settings.hud")} checked=${settings.hud} onChange=${(hud) => set({ hud })} />
        <//>
        <${SettingsCard} icon="globe" title=${T("settings.language")} hint=${T("studio.languageHint")} className="wide">
          <${ChoiceRow} label=${T("settings.langLabel")} hint=${T("settings.langHint")} value=${settings.lang || "auto"} className="lang-select" onChange=${(lang) => set({ lang })}><option value="auto">${T("lang.auto")}</option>${LANGS.map((entry) => html`<option value=${entry.id}>${entry.label}</option>`)}<//>
        <//>`}
      ${tab === "controls" && html`
        <${SettingsCard} icon="gamepad" title=${T("settings.gamepad")} hint=${T("studio.controlsHint")}>
          <${ChoiceRow} label=${T("settings.gamepadDevice")} value=${settings.gamepadIndex || "auto"} onChange=${(gamepadIndex) => set({ gamepadIndex })}><option value="auto">${T("settings.gamepadAuto")}</option>${selectedPadMissing && html`<option value=${selectedPadMissing}>${T("settings.gamepadMissing", { index: selectedPadMissing })}</option>`}${padList.map((pad) => html`<option value=${String(pad.index)}>${pad.index}: ${pad.id.length > 42 ? `${pad.id.slice(0, 42)}…` : pad.id}</option>`)}<//>
          <${ChoiceRow} label=${T("settings.gamepadStick")} value=${settings.gamepadStick || "left"} onChange=${(gamepadStick) => set({ gamepadStick })}><option value="left">${T("settings.gamepadStickLeft")}</option><option value="right">${T("settings.gamepadStickRight")}</option><option value="off">${T("settings.gamepadStickOff")}</option><//>
          <p class="connection-note"><span class=${padList.length ? "connected" : ""}></span>${padList.length ? T("settings.gamepadConnected", { count: padList.length }) : T("settings.gamepadNone")}</p>
        <//>
        <${SettingsCard} icon="screen" title=${T("settings.input")} hint=${T("studio.touchHint")}>
          <${SwitchRow} label=${T("settings.pad")} checked=${settings.pad} onChange=${(pad) => set({ pad })} />
          <${SwitchRow} label=${T("input.monitor")} checked=${settings.showPressedKeys} onChange=${(showPressedKeys) => set({ showPressedKeys })} />
          <${ChoiceRow} label=${T("settings.padLayout")} value=${settings.padLayout || "keypad"} onChange=${(padLayout) => set({ padLayout })}><option value="keypad">${T("pad.layout.keypad")}</option><option value="gamepad">${T("pad.layout.gamepad")}</option><//>
          <label class="range-row"><span>${T("settings.padSize")}<output>${Math.round((settings.padScale || 1) * 100)}%</output></span><input type="range" aria-label=${T("settings.padSize")} min="80" max="140" step="5" value=${Math.round((settings.padScale || 1) * 100)} onInput=${(event) => set({ padScale: Number(event.target.value) / 100 })} /></label>
          <label class="range-row"><span>${T("settings.padOpacity")}<output>${Math.round((settings.padOpacity ?? 1) * 100)}%</output></span><input type="range" aria-label=${T("settings.padOpacity")} min="40" max="100" value=${Math.round((settings.padOpacity ?? 1) * 100)} onInput=${(event) => set({ padOpacity: Number(event.target.value) / 100 })} /></label>
          <${SwitchRow} label=${T("settings.padHaptic")} checked=${settings.padHaptic !== false} onChange=${(padHaptic) => set({ padHaptic })} />
        <//>
        <button class="settings-action wide" onClick=${onControls}><span class="card-symbol"><${Icon} name="keyboard" /></span><span><strong>${T("studio.mappingAction")}</strong><small>${T("studio.controlsHint")}</small></span><${Icon} name="arrow" /></button>`}
      ${tab === "personalise" && html`
        <${SettingsCard} icon="bolt" title=${T("settings.performance")} hint=${T("studio.performanceHint")}>
          <${SwitchRow} label=${T("settings.jit")} hint=${T("settings.jitHint")} checked=${settings.jit} onChange=${(jit) => set({ jit })} />
        <//>
        <${SettingsCard} icon="text" title=${T("settings.fonts")} hint=${T("studio.fontHint")}>
          <${ChoiceRow} label=${T("settings.fontMode")} hint=${T("settings.fontModeHint")} value=${settings.fontMode || "unicode"} onChange=${(fontMode) => set({ fontMode })}>
            <option value="unicode">${T("fontMode.unicode")}</option>
            <option value="en">${T("fontMode.en")}</option>
            <option value="zh">${T("fontMode.zh")}</option>
            <option value="ja">${T("fontMode.ja")}</option>
            <option value="ko">${T("fontMode.ko")}</option>
          <//>
          <p class="settings-note">${T("settings.fontsHint")}</p><button class="text-action" onClick=${onFonts}>${T("studio.fontAction")}<${Icon} name="arrow" size=${17} /></button>
        <//>`}
    </div>
    <${ResetSettings} />
    <div class="settings-footer"><span><${Icon} name="check" size=${15} />${T("studio.autoSaved")}</span><button class="text-action" onClick=${onAbout}>${T("settings.about")}<${Icon} name="arrow" size=${16} /></button></div>
  </section>`;
}

const QUOIN_VERSION = typeof __QUOIN_VERSION__ !== "undefined" ? __QUOIN_VERSION__ : "dev";
export function AboutScreen({ stats, onExport, noticeAvailable, onNotice, noticeEnabled, onNoticeEnabled, noticePreferenceError }) {
  const T = useT();
  const [copied, setCopied] = useState("");
  const rows = [
    ["fps", T("about.fps"), stats.fps ? stats.fps.toFixed(1) : T("word.none")],
    ["ring", T("about.ring"), stats.depthMs === null ? T("word.na") : `${stats.depthMs.toFixed(0)} ms`],
    ["gaps", T("about.gaps"), stats.underruns === null ? T("word.na") : String(stats.underruns)],
    ["av", T("about.av"), stats.latency ? `${stats.latency.toFixed(0)} ms` : T("word.off")],
    ["audio", T("about.audio"), stats.audio],
    ["jit", T("about.jit"), stats.jit ? T("word.yes") : T("word.no")],
    ["iso", T("about.iso"), stats.isolated ? T("word.yes") : T("word.no")],
    ["canvas", T("about.canvas"), stats.size ? stats.size.join(" × ") : T("word.none")],
  ];
  const copy = async () => {
    const text = [T("about.quoinLine", { v: QUOIN_VERSION }), ...rows.map(([, label, value]) => `${label}: ${value}`)].join("\n");
    try { await navigator.clipboard.writeText(text); setCopied(T("about.copied")); }
    catch { setCopied(T("about.copyUnavailable")); }
    setTimeout(() => setCopied(""), 1500);
  };
  return html`<section class="about-page"><div class="page-heading"><div><div class="eyebrow">ABOUT QUOIN</div><h1>${T("about.title")}</h1></div><span class="version-tag">${QUOIN_VERSION}</span></div>
    <div class="diagnostic-export"><p>${T("diagnostic.hint")}</p><button class="primary" onClick=${onExport}>${T("diagnostic.export")}</button></div>
    <details class="diagnostic-panel" open><summary><span><${Icon} name="settings" size=${19} />${T("studio.aboutDetails")}</span><${Icon} name="plus" size=${18} /></summary><p class="diagnostic-hint">${T("manager.diagnosticHint")}</p><div class="stat-grid">${rows.map(([id, label, value]) => html`<div class="stat" key=${id}><div class="k">${label}</div><div class="v">${value}</div></div>`)}</div><button class="text-action" onClick=${copy}>${copied || T("about.copy")}<${Icon} name="arrow" size=${17} /></button></details>
    <div class="diagnostic-export"><button disabled=${!noticeAvailable} onClick=${onNotice}>${T("notice.title")}</button><label><input type="checkbox" checked=${noticeEnabled} onChange=${event => onNoticeEnabled(event.target.checked)} />${T("notice.auto")}</label></div>
    ${noticePreferenceError && html`<p role="alert">${T('notice.storageError')}</p>`}
    <${RuntimeLog} />
    <footer class="about-footer"><span>Quoin · ${QUOIN_VERSION}</span><span>${T("about.licence")}</span></footer>
  </section>`;
}
