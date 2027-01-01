import {createLogFilter, truncateLog, logBytes, MAX_LOG_BYTES} from './log-privacy.js';

export function safeError(error) {
  const text = typeof error === 'string' ? error : typeof error?.message === 'string' ? error.message : '';
  const fault = /instruction fetch from (0x[0-9a-f]{1,8}) at (0x[0-9a-f]{1,8}) \((ARM|Thumb)\)/i.exec(text);
  if (fault) return {code:'guest-instruction-fault',address:fault[1].toLowerCase(),pc:fault[2].toLowerCase(),mode:fault[3].toLowerCase()};
  if (/guest fault/i.test(text)) return {code:'guest-fault'};
  if (/quota|storage|indexeddb|opfs/i.test(text)) return {code:'storage-error'};
  if (/timeout|timed out/i.test(text)) return {code:'timeout'};
  if (/abort|cancel/i.test(text)) return {code:'cancelled'};
  if (/badZip|tooBig|noModule/.test(text)) return {code:/badZip/.test(text)?'invalid-archive':/tooBig/.test(text)?'size-limit':'no-module'};
  return {code:'operation-failed'};
}

export function createRuntimeLog(clock=()=>performance.now(), capacity=200) {
  const started=clock(); let entries=[]; let bytes=0; let privacy=true; const listeners=new Set();
  const filter=createLogFilter();
  const notify=()=>{for(const listener of listeners){try{listener();}catch{}}};
  function record(type, data={}) {
    const row={elapsedMs:Math.max(0,Math.floor(clock()-started)),event:type};
    if (['error','save-error','import-error'].includes(type)) Object.assign(row,safeError(data.message));
    else if (type==='status') {
      if (['status.starting','status.ready','status.none'].includes(data.text)) row.state=data.text;
    } else if(type==='ready') {
      if(Number.isFinite(data.rate) && data.rate>=8000 && data.rate<=192000) row.sampleRate=Math.round(data.rate);
    } else if(!['session-start','exit','library','update','pause','resume','import-start','import-complete'].includes(type)) return;
    const text=typeof data.message==='string'?data.message:typeof data.message?.message==='string'?data.message.message:typeof data.text==='string'?data.text:'';
    if(text) row.detail=privacy?filter.redact(text):truncateLog(text);
    const previous=entries.at(-1);
    const signature=JSON.stringify({...row,elapsedMs:0,detail:undefined});
    if(previous && previous.signature===signature && previous.detail===row.detail) {previous.count=Math.min(10000,previous.count+1);previous.lastElapsedMs=row.elapsedMs;}
    else {
      const size=logBytes(row.detail ?? '')+256;
      entries.push({...row,lastElapsedMs:row.elapsedMs,count:1,signature,size});bytes+=size;
      while(entries.length>Math.max(1,Math.min(200,capacity)) || bytes>MAX_LOG_BYTES) bytes-=entries.shift().size;
    }
    notify();
  }
  function clear(){entries=[];bytes=0;filter.clear();notify();}
  return {record, privacyEnabled:()=>privacy,setPrivacy(enabled){enabled=enabled!==false;if(privacy===enabled)return;privacy=enabled;clear();}, snapshot:()=>entries.map(({signature,size,...row})=>({...row})), clear,subscribe(listener){listeners.add(listener);return()=>listeners.delete(listener);}};
}
export const runtimeLog=createRuntimeLog();
try { runtimeLog.setPrivacy(globalThis.localStorage.getItem('quoin.logPrivacy') !== 'false'); } catch {}
export function setLogPrivacy(enabled) {
  runtimeLog.setPrivacy(enabled);
  try {globalThis.localStorage.setItem('quoin.logPrivacy',String(enabled));return true;}catch{return false;}
}
