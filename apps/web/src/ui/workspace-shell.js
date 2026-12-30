import { useRef } from 'preact/hooks';
import { upwardSwipe } from './player-input.js';
import { html, useT } from "./runtime.js";
import { Icon, BrandMark } from "./icons.js";

const VERSION = typeof __QUOIN_VERSION__ !== "undefined" ? __QUOIN_VERSION__ : "dev";

export function WorkspaceShell({ view, count, starting, status, ready, currentName, paused, barShown, fullscreen,
  onHideBar, onShowBar, onNavigate, onBack, onImport, onPause, onText, onFullscreen, rotation, onRotate, padVisible, keysVisible, onTogglePad, onToggleKeys, onDiagnostics, children }) {
  const T = useT();
  const playing = view === "play";
  const barSwipe = useRef(null);
  const revealPressed = useRef(false);
  const title = view === "settings" ? T("settings.title") : view === "about" ? T("about.title") : T("lib.title");
  const notice = status && !["status.none", "status.ready", "status.starting"].includes(status);
  return html`<div class=${`workspace ${playing ? "is-playing" : ""}`}>
    <a class="skip-link" href="#main-content" onClick=${(event) => { event.preventDefault(); document.getElementById("main-content")?.focus(); }}>${T("studio.skip")}</a>
    ${!playing && html`<aside class="sidebar">
      <button class="brand" onClick=${() => onNavigate("library")} aria-label=${T("studio.home")}><span class="brand-mark"><${BrandMark} /></span><span>Quoin<span class="brand-edition">EMULATOR CONSOLE</span></span></button>
      <div class="nav-label">${T("manager.console")}</div>
      <nav aria-label=${T("studio.navigation")}>
        ${[["library", "library", T("lib.title")], ["settings", "settings", T("settings.title")], ["about", "info", T("about.title")]].map(([id, icon, label]) => html`
          <button class=${`nav-item ${view === id ? "active" : ""}`} aria-current=${view === id ? "page" : undefined} onClick=${() => onNavigate(id)}><${Icon} name=${icon} /><span>${label}</span>${id === "library" && html`<span class="nav-count">${String(count).padStart(2, "0")}</span>`}</button>`)}
      </nav>
      ${ready && html`<button class="return-game" onClick=${onBack}><${Icon} name="play" /><span>${T("studio.returnGame")}</span></button>`}
      <div class="sidebar-note"><span class="local-symbol"><${Icon} name="screen" size=${22} /></span><strong>${T("manager.runtimeLabel")}</strong><p>${T("manager.storageHint")}</p><span class="local-tag"><i></i>${T("manager.localRuntime")}</span></div>
      <div class="sidebar-footer"><span>QUOIN WEB</span><span>${VERSION}</span></div>
    </aside>`}
    <div class="workspace-body">
      ${playing ? html`<header class=${`player-bar ${barShown ? "" : "hidden-bar"}`} inert=${!barShown} aria-hidden=${!barShown}
        onPointerDown=${event => { if (event.target.closest('button')) return; barSwipe.current={id:event.pointerId,x:event.clientX,y:event.clientY}; event.currentTarget.setPointerCapture?.(event.pointerId); }}
        onPointerMove=${event => { if(upwardSwipe(barSwipe.current,event)) {barSwipe.current=null;onHideBar();} }}
        onPointerUp=${()=>{barSwipe.current=null;}} onPointerCancel=${()=>{barSwipe.current=null;}}>
        <button class="player-bar-handle" aria-label=${T('player.hideBar')} title=${T('player.hideBarHint')}
          onPointerDown=${event => { barSwipe.current = {id:event.pointerId,x:event.clientX,y:event.clientY}; event.currentTarget.setPointerCapture?.(event.pointerId); }}
          onPointerMove=${event => { if (upwardSwipe(barSwipe.current,event)) { barSwipe.current=null; onHideBar(); } }}
          onPointerUp=${() => { barSwipe.current=null; }} onPointerCancel=${() => { barSwipe.current=null; }}
          onClick=${onHideBar}><span aria-hidden="true">⌃</span></button>
        <button class="icon-button bar-back" onClick=${onBack} aria-label=${T("player.back")} title=${T("player.back")}><${Icon} name="back" /></button>
        <span class="player-divider"></span><span class="bar-title">${currentName}</span><span class=${`dot ${paused ? "paused" : ""}`} title=${paused ? T("player.paused") : T("player.running")}></span><span class="spacer"></span>
        <button onClick=${onPause} aria-label=${paused ? T("player.resume") : T("player.pause")}><${Icon} name=${paused ? "play" : "pause"} size=${17} /><span>${paused ? T("player.resume") : T("player.pause")}</span></button>
        <button disabled=${paused} onClick=${onText} aria-label=${T("player.text")}><${Icon} name="text" size=${17} /><span>${T("player.text")}</span></button>
        <button aria-label=${T("input.show")} title=${T("input.show")} aria-pressed=${!!padVisible} onClick=${onTogglePad}><${Icon} name="gamepad" size=${17} /></button>
        <button aria-label=${T("input.monitor")} title=${T("input.monitor")} aria-pressed=${!!keysVisible} onClick=${onToggleKeys}><${Icon} name="keyboard" size=${17} /></button>
        <button aria-label=${T("diagnostic.export")} title=${T("diagnostic.export")} onClick=${onDiagnostics}><${Icon} name="save" size=${17} /></button>
        <button onClick=${onRotate} aria-label=${T("player.rotate", { angle: rotation })} title=${T("player.rotate", { angle: rotation })}><${Icon} name="rotate" size=${18} /><span>${rotation}°</span></button>
        <button onClick=${onFullscreen} aria-label=${fullscreen ? T("player.exitFullscreen") : T("player.fullscreen")} title=${fullscreen ? T("player.exitFullscreen") : T("player.fullscreen")}><${Icon} name="expand" size=${18} /><span>${T("player.fullscreen")}</span></button>
        <button class="icon-button" onClick=${() => onNavigate("settings")} aria-label=${T("player.settings")} title=${T("player.settings")}><${Icon} name="settings" /></button>
      </header>` : html`<header class="topbar"><button class="mobile-brand" aria-label=${T("studio.home")} onClick=${() => onNavigate("library")}><${BrandMark} size=${24} /><b>Quoin</b></button><div class="breadcrumb"><span>${T("manager.console")}</span><span class="breadcrumb-slash">/</span><strong>${title}</strong></div><div class="topbar-right">${starting ? html`<span class="status-badge"><i class="busy-dot"></i>${T("status.starting")}</span>` : html`<span class="status-badge"><i></i>${T("manager.idle")}</span>`}</div></header>`}
      ${playing && !barShown && html`<button class="player-bar-reveal" aria-label=${T('player.showBar')}
        onPointerDown=${()=>{revealPressed.current=true;}}
        onPointerCancel=${()=>{revealPressed.current=false;}}
        onClick=${event=>{if(event.detail===0 || revealPressed.current) {revealPressed.current=false;onShowBar();}}}>⌄ ${T('player.toolbar')}</button>`}
      <main id="main-content" tabindex="-1" class=${playing ? "play-main" : "workspace-main"}>
        ${notice && html`<div class="notice" role="status"><${Icon} name="info" size=${18} /><span>${T(status)}</span></div>`}
        ${children}
      </main>
      ${!playing && html`<nav class="mobile-nav" aria-label=${T("studio.navigation")}>${[["library", "library", T("lib.title")], ["settings", "settings", T("settings.title")], ["about", "info", T("about.title")]].map(([id, icon, label]) => html`<button aria-current=${view === id ? "page" : undefined} class=${view === id ? "active" : ""} onClick=${() => onNavigate(id)}><${Icon} name=${icon} size=${21} /><span>${label}</span></button>`)}</nav>`}
    </div>
  </div>`;
}
