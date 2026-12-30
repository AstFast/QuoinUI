import test from 'node:test';
import assert from 'node:assert/strict';
import { createRuntimeLog, safeError } from '../src/shared/runtime-log.js';
import { diagnosticReport } from '../src/shared/diagnostics.js';
test('runtime errors retain only necessary guest fault fields',()=>{
  const secret='C:\\Users\\Alice\\private-game.mod https://private.test/?token=secret alice@example.com';
  const log=createRuntimeLog(()=>100);
  log.record('error',{message:`${secret} instruction fetch from 0x00000000 at 0x10001234 (ARM)`,filename:secret});
  log.record('status',{text:secret});log.record('input',{text:secret});
  assert.equal(log.snapshot().length,1);
  assert.equal(log.snapshot()[0].pc,'0x10001234');
  assert(!JSON.stringify(log.snapshot()).includes('Alice'));
  assert.deepEqual(safeError(secret),{code:'operation-failed'});
});
test('bounded memory, consecutive deduplication and clear notifications',()=>{
  let time=0,notifications=0;
  const log=createRuntimeLog(()=>time,3);const unsubscribe=log.subscribe(()=>notifications++);
  log.record('pause');log.record('pause');assert.equal(log.snapshot()[0].count,2);
  for(const event of ['resume','exit','session-start']){time+=155;log.record(event);}
  assert.equal(log.snapshot().length,3);
  assert(log.snapshot().every(row=>row.elapsedMs%100===0));
  log.clear();assert.deepEqual(log.snapshot(),[]);assert(notifications>0);unsubscribe();
});
test('diagnostic report rejects identifiers and untrusted metadata',()=>{
  const secret='Alice-private-game.mod';
  const report=diagnosticReport({version:'test',stats:{audio:secret},settings:{lang:secret},library:[{module:secret,saveBytes:999}],status:secret,environment:{userAgent:secret,language:secret,url:secret,opfs:true},imports:[{status:'failed',error:secret}],logs:[{event:'error',message:secret,path:secret,code:'operation-failed',pc:'private'}]});
  assert(!JSON.stringify(report).includes(secret));assert(!JSON.stringify(report).includes('999'));
  assert.deepEqual(report.environment,{opfs:true});assert.equal(report.logs[0].pc,undefined);
});

test('privacy is enabled by default; changing modes discards previous records',()=>{
  const log=createRuntimeLog(()=>100);
  const secret='C:/Users/Alice/private.mod';
  assert.equal(log.privacyEnabled(),true);
  log.record('error',{message:secret});
  assert(!JSON.stringify(log.snapshot()).includes(secret));
  log.setPrivacy(false);assert.deepEqual(log.snapshot(),[]);
  log.record('error',{message:secret});
  assert.equal(log.snapshot()[0].detail,secret);
  const base={version:'test',stats:{},settings:{},library:[],status:secret,logs:log.snapshot()};
  assert(!JSON.stringify(diagnosticReport(base)).includes(secret));
  assert(JSON.stringify(diagnosticReport({...base,privacyFiltered:false})).includes(secret));
  log.setPrivacy(true);assert.deepEqual(log.snapshot(),[]);
  log.record('error',{message:secret});
  assert(!JSON.stringify(log.snapshot()).includes(secret));
});

test('debug fault reports survive logging and export only with privacy disabled',()=>{
  const log=createRuntimeLog(()=>100);
  const message='instruction fetch from 0x00001000 at 0x00001000 (ARM)\n\nQuoinHLE debug diagnostics v1\n'+'registers '.repeat(700);
  const base={version:'test',stats:{},settings:{},library:[],status:'ready'};
  log.record('error',{message});
  assert.equal(log.snapshot()[0].detail,undefined);
  log.setPrivacy(false);
  log.record('error',{message});
  assert.equal(log.snapshot()[0].detail,message);
  assert.equal(log.snapshot()[0].code,'guest-instruction-fault');
  assert.equal(diagnosticReport({...base,logs:log.snapshot(),privacyFiltered:false}).logs[0].detail,message);
  assert.equal(diagnosticReport({...base,logs:log.snapshot()}).logs[0].detail,undefined);
  log.record('error',{message:'x'.repeat(20000)});
  assert.equal(log.snapshot()[1].detail.length,16384);
});
