import { safeError } from './runtime-log.js';
import {createLogFilter, truncateLog, logBytes, MAX_LOG_BYTES} from './log-privacy.js';
// Deliberately whitelist fields: reports never serialize package bytes, saves or storage keys.
export function diagnosticReport({ version, stats, settings, library, environment = {}, status, imports = [], logs = [], privacyFiltered = true }) {
  const filter=createLogFilter();
  const detail=text=>privacyFiltered === false?truncateLog(text):filter.redact(text);
  const statusText=String(status ?? '');
  const rows=logs.slice(-200).map(row=>Object.fromEntries(Object.entries(row).flatMap(([key,value])=> {
    if(key==='detail' && typeof value==='string') return [[key,detail(value)]];
    const valid=['elapsedMs','lastElapsedMs','count','sampleRate'].includes(key) ? Number.isFinite(value) && value>=0 :
      key==='event' ? ['error','save-error','import-error','status','ready','session-start','exit','library','update','pause','resume','import-start','import-complete'].includes(value) :
      key==='code' ? ['guest-instruction-fault','guest-fault','storage-error','timeout','cancelled','invalid-archive','size-limit','no-module','operation-failed'].includes(value) :
      ['address','pc'].includes(key) ? typeof value==='string' && /^0x[0-9a-f]{1,8}$/.test(value) :
      key==='mode' ? ['arm','thumb'].includes(value) : key==='state' && ['status.starting','status.ready','status.none'].includes(value);
    return valid?[[key,value]]:[];
  })));
  let bytes=rows.reduce((sum,row)=>sum+logBytes(row.detail??'')+256,0);
  while(bytes>MAX_LOG_BYTES) bytes-=logBytes(rows.shift().detail??'')+256;
  return {
    schemaVersion: 3, version: /^[\w.-]{1,40}$/.test(version) ? version : 'unknown',
    privacyFiltered: privacyFiltered !== false,
    status: privacyFiltered === false ? truncateLog(statusText) : ['ready','starting','status.none','status.ready','status.starting'].includes(status) ? status : safeError(status).code,
    ...(statusText ? {statusDetail:detail(statusText)} : {}),
    environment: Object.fromEntries(['secureContext','isolated','opfs','webLocks','sharedArrayBuffer'].filter(key=>typeof environment[key]==='boolean').map(key=>[key,environment[key]])),
    runtime: Object.fromEntries(["fps", "depthMs", "underruns", "latency", "audio", "jit", "isolated", "size"].map((key) => [key, typeof stats[key]==='boolean' || Number.isFinite(stats[key]) ? stats[key] : key==='size' && Array.isArray(stats[key]) && stats[key].length===2 && stats[key].every(Number.isFinite) ? stats[key] : key==='audio' && ['running','suspended','closed','off','unavailable','unsupported'].includes(stats[key]) ? stats[key] : null])),
    preferences: Object.fromEntries(["volume", "muted", "pad", "showPressedKeys", "integer", "hud", "sync", "jit"].map(key=>[key,typeof settings[key]==='boolean'||Number.isFinite(settings[key])?settings[key]:null])),
    library: { applications: library.length },
    imports: imports.slice(-200).map(({ status, error }) => ({ status: ['imported','skipped','failed'].includes(status)?status:'unknown', ...(error ? { error: privacyFiltered === false ? truncateLog(String(error?.message ?? error)) : {...safeError(error),detail:detail(String(error?.message ?? error))} } : {}) })),
    logs: rows,
  };
}
