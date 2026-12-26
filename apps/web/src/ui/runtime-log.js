import { useEffect, useState } from 'preact/hooks';
import { html } from './runtime.js';
import { runtimeLog, setLogPrivacy } from '../shared/runtime-log.js';
export function RuntimeLog() {
  const [entries,setEntries]=useState(()=>runtimeLog.snapshot());
  const [privacy,setPrivacy]=useState(()=>runtimeLog.privacyEnabled());
  const [error,setError]=useState('');
  useEffect(()=>runtimeLog.subscribe(()=>{setEntries(runtimeLog.snapshot());setPrivacy(runtimeLog.privacyEnabled());}),[]);
  const exportLog=()=>{
    const url=URL.createObjectURL(new Blob([JSON.stringify({schema:1,privacyFiltered:privacy,version:typeof __QUOIN_VERSION__ !== 'undefined' ? __QUOIN_VERSION__ : 'dev',entries:runtimeLog.snapshot()},null,2)],{type:'application/json'}));
    const link=document.createElement('a');link.href=url;link.download='quoin-runtime-log.json';link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
  };
  return html`<section class="diagnostic-panel"><h2>运行日志</h2><label><input type="checkbox" checked=${privacy} onChange=${event=>{const enabled=event.target.checked;if(!enabled&&!confirm('关闭隐私过滤后，新日志可能包含游戏名、路径和原始错误文本。切换会清空现有日志。是否继续？')){event.target.checked=true;return;}if(!setLogPrivacy(enabled))setError('偏好无法保存，仅本次页面生效。');else setError('');}}/>隐私过滤（默认开启）</label><p>${privacy?'已过滤游戏名、路径和原始错误文本。':'隐私过滤已关闭：新日志可能包含敏感文本，分享前请检查。'}切换模式会清空已有日志。日志仅在本页内存保留最近 200 条，不上传；两种模式均不新增采集输入或存档内容。</p><p role="status">${error}</p><div class="actions"><button onClick=${exportLog}>导出日志</button><button onClick=${()=>runtimeLog.clear()}>清空日志</button></div><pre style="max-height:320px;overflow:auto;white-space:pre-wrap" aria-label="运行日志">${entries.length?entries.map(row=>JSON.stringify(row)).join('\n'):'暂无运行事件'}</pre></section>`;
}
