import { useEffect, useState } from 'preact/hooks';
import { html, useT } from './runtime.js';
import { useDialogFocus } from './dialog-focus.js';
const KEY = 'quoin.appearance';
export const defaults = { theme: 'modern', decoration: 'auto', intensity: 35, motion: false, accent: '' };
export function normalizeAppearance(value = {}) {
  return { theme: ['modern','retro','christmas'].includes(value.theme) ? value.theme : 'modern', decoration: ['auto','none','grid','snow'].includes(value.decoration) ? value.decoration : 'auto', intensity: Number.isFinite(Number(value.intensity)) ? Math.max(0,Math.min(100,Number(value.intensity))) : 35, motion: value.motion === true, accent: /^#[0-9a-f]{6}$/i.test(value.accent) ? value.accent : '' };
}
export function Appearance({ playing = false }) {
  const T = useT();
  const [value, setValue] = useState(() => { try { return normalizeAppearance(JSON.parse(localStorage.getItem(KEY)) || {}); } catch { return {...defaults}; } });
  const [guide, setGuide] = useState(() => { try { return !localStorage.getItem('quoin.workspaceReady'); } catch { return true; } });
  const [error,setError] = useState('');
  useDialogFocus(guide && !playing ? 'workspace-guide' : '');
  useEffect(() => {
    document.documentElement.dataset.theme = value.theme;
    document.documentElement.dataset.decoration = playing ? 'none' : value.decoration === 'auto' ? value.theme === 'christmas' ? 'snow' : 'grid' : value.decoration;
    document.documentElement.dataset.motion = String(value.motion && !playing);
    document.documentElement.style.setProperty('--decoration-opacity', value.intensity / 100);
    for (const name of ['--accent','--ink','--focus']) value.accent ? document.documentElement.style.setProperty(name,value.accent) : document.documentElement.style.removeProperty(name);
    try { localStorage.setItem(KEY,JSON.stringify(value)); setError(''); } catch { setError('appearance.saveError'); }
  },[value,playing]);
  useEffect(() => {
    const reset = () => setValue({...defaults});
    window.addEventListener('quoin-reset-appearance', reset);
    return () => window.removeEventListener('quoin-reset-appearance', reset);
  }, []);
  const set = patch => setValue(normalizeAppearance({...value,...patch}));
  const controls = html`<div class="theme-choices">${['modern','retro','christmas'].map(id => html`<button type="button" aria-pressed=${value.theme===id} onClick=${()=>set({theme:id})}><strong>${T(`appearance.${id}`)}</strong><small>${T(`appearance.${id}Hint`)}</small></button>`)}</div>
    <label class="setting-row">${T('appearance.decoration')}<select value=${value.decoration} onChange=${e=>set({decoration:e.target.value})}>${['auto','none','grid','snow'].map(id=>html`<option value=${id}>${T(`appearance.${id}`)}</option>`)}</select></label>
    <label class="setting-row">${T('appearance.intensity')}<input aria-label=${T('appearance.intensity')} type="range" min="0" max="100" value=${value.intensity} onInput=${e=>set({intensity:Number(e.target.value)})}/></label>
    <label class="setting-row">${T('appearance.accent')}<input aria-label=${T('appearance.accent')} type="color" value=${value.accent || '#54d8cb'} onInput=${e=>set({accent:e.target.value})}/><button onClick=${()=>set({accent:''})}>${T('appearance.default')}</button></label>
    <label class="setting-row">${T('appearance.motion')}<input type="checkbox" checked=${value.motion} onChange=${e=>set({motion:e.target.checked})}/></label>`;
  return html`<details open=${guide || undefined} class="settings-card appearance-card" style=${{display:playing ? "none" : undefined}}><summary>${T('appearance.title')}</summary>${controls}<p role="status">${error && T(error)}</p><button onClick=${()=>setGuide(true)}>${T('appearance.reopen')}</button>
    ${guide && !playing && html`<div class="workspace-guide" role="dialog" aria-modal="true" aria-label=${T('guide.title')}><div><div class="eyebrow">QUOIN / SETUP</div><h1>${T('guide.headline')}</h1><p>${T('guide.library')}</p><p>${T('guide.storage')}</p>${controls}<button class="primary" onClick=${()=>{try {localStorage.setItem('quoin.workspaceReady','1');setGuide(false);} catch {setError('guide.saveError');}}}>${T('guide.enter')}</button><button onClick=${()=>setGuide(false)}>${T('guide.once')}</button><p role="status">${error && T(error)}</p></div></div>`}
  </details>`;
}

export function ResetSettings() {
  const T = useT();
  const [error,setError] = useState('');
  return html`<section class="settings-card"><div class="setting-row"><span><strong>${T('reset.title')}</strong><small>${T('reset.hint')}</small></span><button onClick=${()=>window.dispatchEvent(new Event('quoin-reset-appearance'))}>${T('reset.appearance')}</button><button onClick=${()=>{if(confirm(T('reset.confirm'))) {try {localStorage.removeItem('quoin.settings');localStorage.removeItem('quoin.logPrivacy');localStorage.removeItem(KEY);location.reload();} catch {setError('reset.failed');}}}}>${T('reset.emulator')}</button></div><p role="status">${error && T(error)}</p></section>`;
}
