import { useEffect, useState } from 'preact/hooks';
import { html } from './runtime.js';
import { useDialogFocus } from './dialog-focus.js';
const KEY = 'quoin.appearance';
export const defaults = { theme: 'modern', decoration: 'auto', intensity: 35, motion: false, accent: '' };
export function normalizeAppearance(value = {}) {
  return { theme: ['modern','retro','christmas'].includes(value.theme) ? value.theme : 'modern', decoration: ['auto','none','grid','snow'].includes(value.decoration) ? value.decoration : 'auto', intensity: Number.isFinite(Number(value.intensity)) ? Math.max(0,Math.min(100,Number(value.intensity))) : 35, motion: value.motion === true, accent: /^#[0-9a-f]{6}$/i.test(value.accent) ? value.accent : '' };
}
export function Appearance({ playing = false }) {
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
    try { localStorage.setItem(KEY,JSON.stringify(value)); setError(''); } catch { setError('无法保存外观设置，请检查浏览器存储权限。'); }
  },[value,playing]);
  useEffect(() => {
    const reset = () => setValue({...defaults});
    window.addEventListener('quoin-reset-appearance', reset);
    return () => window.removeEventListener('quoin-reset-appearance', reset);
  }, []);
  const set = patch => setValue(normalizeAppearance({...value,...patch}));
  const controls = html`<div class="theme-choices">${[['modern','现代','石墨 · 青绿'],['retro','复古','橄榄 · 琥珀'],['christmas','圣诞','冬青 · 暖金']].map(([id,name,hint]) => html`<button type="button" aria-pressed=${value.theme===id} onClick=${()=>set({theme:id})}><strong>${name}</strong><small>${hint}</small></button>`)}</div>
    <label class="setting-row">装饰样式<select value=${value.decoration} onChange=${e=>set({decoration:e.target.value})}>${[['auto','跟随主题'],['none','无'],['grid','网格'],['snow','雪点']].map(([id,label])=>html`<option value=${id}>${label}</option>`)}</select></label>
    <label class="setting-row">装饰强度<input aria-label="装饰强度" type="range" min="0" max="100" value=${value.intensity} onInput=${e=>set({intensity:Number(e.target.value)})}/></label>
    <label class="setting-row">强调色<input aria-label="强调色" type="color" value=${value.accent || '#54d8cb'} onInput=${e=>set({accent:e.target.value})}/><button onClick=${()=>set({accent:''})}>主题默认</button></label>
    <label class="setting-row">装饰动画（游戏运行时停止）<input type="checkbox" checked=${value.motion} onChange=${e=>set({motion:e.target.checked})}/></label>`;
  return html`<details open=${guide || undefined} class="settings-card appearance-card" style=${{display:playing ? "none" : undefined}}><summary>主题与工作台</summary>${controls}<p role="status">${error}</p><button onClick=${()=>setGuide(true)}>重新打开引导</button>
    ${guide && !playing && html`<div class="workspace-guide" role="dialog" aria-modal="true" aria-label="首次使用引导"><div><div class="eyebrow">QUOIN / SETUP</div><h1>你的游戏，你的工作台。</h1><p>Web 使用此浏览器的内置游戏库。通过「导入」选择多个游戏或 ZIP，已有游戏和存档会自动恢复，无需每次重新导入。</p><p>浏览器不能像桌面端一样永久扫描任意本地目录。请使用同一浏览器和站点地址，并定期导出存档备份。</p>${controls}<button class="primary" onClick=${()=>{try {localStorage.setItem('quoin.workspaceReady','1');setGuide(false);} catch {setError('无法保存引导状态。');}}}>进入游戏库</button><button onClick=${()=>setGuide(false)}>仅本次使用</button><p role="status">${error}</p></div></div>`}
  </details>`;
}

export function ResetSettings() {
  const [error,setError] = useState('');
  return html`<section class="settings-card"><div class="setting-row"><span><strong>重置设置</strong><small>保留游戏、存档和游戏库</small></span><button onClick=${()=>window.dispatchEvent(new Event('quoin-reset-appearance'))}>重置外观</button><button onClick=${()=>{if(confirm('恢复默认界面及模拟器设置？游戏、存档和单游戏配置会保留，页面将重新加载。')) {try {localStorage.removeItem('quoin.settings');localStorage.removeItem('quoin.logPrivacy');localStorage.removeItem(KEY);location.reload();} catch {setError('无法重置设置。');}}}}>重置模拟器设置</button></div><p role="status">${error}</p></section>`;
}
