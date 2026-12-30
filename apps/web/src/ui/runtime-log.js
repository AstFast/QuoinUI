import { useEffect, useState } from 'preact/hooks';
import { html, useT } from './runtime.js';
import { runtimeLog, setLogPrivacy } from '../shared/runtime-log.js';
export function RuntimeLog() {
  const T = useT();
  const [entries,setEntries]=useState(()=>runtimeLog.snapshot());
  const [privacy,setPrivacy]=useState(()=>runtimeLog.privacyEnabled());
  const [error,setError]=useState('');
  useEffect(()=>runtimeLog.subscribe(()=>{setEntries(runtimeLog.snapshot());setPrivacy(runtimeLog.privacyEnabled());}),[]);
  const exportLog=()=>{
    const url=URL.createObjectURL(new Blob([JSON.stringify({schema:1,privacyFiltered:privacy,version:typeof __QUOIN_VERSION__ !== 'undefined' ? __QUOIN_VERSION__ : 'dev',entries:runtimeLog.snapshot()},null,2)],{type:'application/json'}));
    const link=document.createElement('a');link.href=url;link.download='quoin-runtime-log.json';link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
  };
  return html`<section class="diagnostic-panel"><h2>${T('log.title')}</h2><label><input type="checkbox" checked=${privacy} onChange=${event=>{const enabled=event.target.checked;if(!enabled&&!confirm(T('log.confirmRaw'))){event.target.checked=true;return;}if(!setLogPrivacy(enabled))setError('log.preferenceError');else setError('');}}/>${T('log.privacy')}</label><p>${T(privacy?'log.filtered':'log.raw')} ${T('log.retention')}</p><p role="status">${error && T(error)}</p><div class="actions"><button onClick=${exportLog}>${T('log.export')}</button><button onClick=${()=>runtimeLog.clear()}>${T('log.clear')}</button></div><pre style="max-height:320px;overflow:auto;white-space:pre-wrap" aria-label=${T('log.title')}>${entries.length?entries.map(row=>JSON.stringify(row)).join('\n'):T('log.empty')}</pre></section>`;
}
