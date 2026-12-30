import { safeError } from './runtime-log.js';
// Deliberately whitelist fields: reports never serialize package bytes, saves or storage keys.
export function diagnosticReport({ version, stats, settings, library, environment = {}, status, imports = [], logs = [], privacyFiltered = true }) {
  return {
    schemaVersion: 2, version: /^[\w.-]{1,40}$/.test(version) ? version : 'unknown',
    privacyFiltered: privacyFiltered !== false,
    status: privacyFiltered === false ? String(status ?? '').slice(0,2048) : ['ready','starting','status.none','status.ready','status.starting'].includes(status) ? status : safeError(status).code,
    environment: Object.fromEntries(['secureContext','isolated','opfs','webLocks','sharedArrayBuffer'].filter(key=>typeof environment[key]==='boolean').map(key=>[key,environment[key]])),
    runtime: Object.fromEntries(["fps", "depthMs", "underruns", "latency", "audio", "jit", "isolated", "size"].map((key) => [key, typeof stats[key]==='boolean' || Number.isFinite(stats[key]) ? stats[key] : key==='size' && Array.isArray(stats[key]) && stats[key].length===2 && stats[key].every(Number.isFinite) ? stats[key] : key==='audio' && ['running','suspended','closed','off','unavailable','unsupported'].includes(stats[key]) ? stats[key] : null])),
    preferences: Object.fromEntries(["volume", "muted", "pad", "showPressedKeys", "integer", "hud", "sync", "jit"].map(key=>[key,typeof settings[key]==='boolean'||Number.isFinite(settings[key])?settings[key]:null])),
    library: { applications: library.length },
    imports: imports.map(({ status, error }) => ({ status: ['imported','skipped','failed'].includes(status)?status:'unknown', ...(error ? { error: privacyFiltered === false ? String(error?.message ?? error).slice(0,2048) : safeError(error) } : {}) })),
    logs: logs.slice(-200).map(row=>Object.fromEntries(Object.entries(row).filter(([key,value])=>
      key==='detail' ? privacyFiltered === false && typeof value==='string' && value.length<=16384 :
      ['elapsedMs','count','sampleRate'].includes(key) ? Number.isFinite(value) :
      key==='event' ? ['error','save-error','import-error','status','ready','session-start','exit','library','update','pause','resume','import-start','import-complete'].includes(value) :
      key==='code' ? ['guest-instruction-fault','guest-fault','storage-error','timeout','cancelled','invalid-archive','size-limit','no-module','operation-failed'].includes(value) :
      ['address','pc'].includes(key) ? /^0x[0-9a-f]{1,8}$/.test(value) :
      key==='mode' ? ['arm','thumb'].includes(value) : key==='state' && ['status.starting','status.ready','status.none'].includes(value)))),
  };
}
