import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { parseNotice, planNotice, readNoticeState, noticeContent } from '../../../shared/release-notice.mjs';
import { releaseNotice, disableReleaseNotices, claimReleaseNotice, changeReleaseNoticePreference } from '../src/engine/release-notice.js';
const source = JSON.stringify({"schema": 1, "enabled": true, "version": "0.0.1", "sequence": 20261223, "platforms": ["web", "qt"], "content": {"en": {"title": "Recent updates", "items": ["Built-in fonts for Chinese, English, Japanese and Korean.", "Improved desktop audio replenishment and Web session cleanup.", "Web screen rotation with matching touch coordinates."]}, "zh-CN": {"title": "近期更新", "items": ["内置中文、英文、日文和韩文字体。", "改进桌面音频补给，以及 Web 游戏退出清理。", "Web 新增画面旋转，并同步适配触控坐标。"]}}});
const version = JSON.parse(source).version;
const sequence = JSON.parse(source).sequence;
const now = 2 * 86400000;
const state = (seq=sequence-1, lastShown=0, disabled=false) => JSON.stringify({sequence:seq,lastShown,disabled});

test('both platforms share bounded, version-matched release data with English fallback',()=>{
  for (const platform of ['qt','web']) assert.ok(parseNotice(source,version,platform));
  assert.equal(parseNotice(source,'wrong','web'),null);
  const notice=parseNotice(source,version,'qt');
  assert.equal(noticeContent(notice,'ja'),notice.content.en);
  assert.equal(noticeContent(notice,'zh_CN'),notice.content['zh-CN']);
});
test('first installation establishes a baseline; an upgrade shows once across restarts',()=>{
  const first=planNotice(source,version,'web',null,now);
  assert.equal(first.show,false);assert.equal(first.next.sequence,sequence);
  const upgrade=planNotice(source,version,'web',state(),now);
  assert.equal(upgrade.show,true);assert.equal(upgrade.next.lastShown,now);
  assert.equal(planNotice(source,version,'web',JSON.stringify(upgrade.next),now+86400000).show,false);
});
test('rollbacks, rapid updates, opt-out, corrupt storage and backward clocks do not spam',()=>{
  for (const previous of [state(sequence+1),state(sequence-1,now-1),state(sequence-1,0,true),state(sequence-1,now+1),'broken','x'.repeat(513)]) {
    const result=planNotice(source,version,'qt',previous,now);
    assert.equal(result.show,false);
    assert.equal(planNotice(source,version,'qt',JSON.stringify(result.next),now+86400000).show,false);
  }
  assert.equal(readNoticeState('broken').sequence,0);
});
test('unknown commands, URLs, oversized text, controls and unexpected fields fail closed',()=>{
  const variants=[{action:'open',url:'https://example.com'}, {sequence:1.5}, {platforms:['web','game']}, {schema:2}, {content:{en:{title:'Title',items:['x'.repeat(301)]}}}, {content:{en:{title:'Title',items:['\u202eunsafe']}}}, {content:{en:{title:'Title',items:['x'],html:'<script/>'}}}];
  for(const patch of variants) assert.equal(parseNotice(JSON.stringify({...JSON.parse(source),...patch}),version,'web'),null);
  assert.equal(parseNotice('x'.repeat(4097),version,'web'),null);
});
test('bundled text stays literal and a publisher can retract the notice without enabling popups',()=>{
  const literal=JSON.stringify({...JSON.parse(source),content:{en:{title:'<img src=x>',items:['<script>alert(1)</script>']}}});
  assert.equal(parseNotice(literal,version,'web').content.en.title,'<img src=x>');
  const disabled=JSON.stringify({...JSON.parse(source),enabled:false});
  assert.equal(planNotice(disabled,version,'web',state(),now).show,false);
  assert.equal(planNotice(disabled,version,'web',state(),now).notice,null);
});

test('failed preference storage suppresses auto popups and reports failed opt-out',()=>{
  const storage={getItem:()=>state(),setItem:()=>{throw new Error('quota');}};
  const result=releaseNotice(source,storage,version,now);
  assert.equal(result.show,false);
  assert.ok(result.notice,'manual reading remains available');
  assert.equal(disableReleaseNotices(true,storage),false);
});
test('successful consumption commits before display, persists opt-out, and cannot repeat',()=>{
  let saved=state();const storage={getItem:()=>saved,setItem:(_key,value)=>{saved=value;}};
  assert.equal(releaseNotice(source,storage,version,now).show,true);
  assert.equal(releaseNotice(source,storage,version,now+86400000).show,false);
  assert.equal(disableReleaseNotices(true,storage),true);
  assert.equal(JSON.parse(saved).disabled,true);
});

test('concurrent launches cannot claim the same announcement twice',async()=>{
  let saved=state();let held=false;
  const platform={localStorage:{getItem:()=>saved,setItem:(_key,value)=>{saved=value;}},navigator:{locks:{request:async(_name,_options,run)=>{
    if(held) return run(null);held=true;
    try {await Promise.resolve();return await run({});}finally{held=false;}
  }}}};
  const results=await Promise.all([claimReleaseNotice(source,platform,version),claimReleaseNotice(source,platform,version)]);
  assert.equal(results.filter(result=>result.show).length,1);
  assert.equal(await changeReleaseNoticePreference(true,platform),true);
  assert.equal(JSON.parse(saved).disabled,true);
});
test('missing or blocked cross-tab locks keep manual notes available without auto popups',async()=>{
  for(const navigator of [{},{locks:{request:async()=>{throw new Error('blocked');}}}]) {
    let saved=state();const platform={navigator,localStorage:{getItem:()=>saved,setItem:(_key,value)=>{saved=value;}}};
    const result=await claimReleaseNotice(source,platform,version);
    assert.equal(result.show,false);assert.ok(result.notice);
  }
});

test('a blocked localStorage getter cannot crash startup or enable automatic popups',async()=>{
  const platform={get localStorage(){throw new Error('SecurityError');},navigator:{}};
  const result=await claimReleaseNotice(source,platform,version);
  assert.equal(result.show,false);assert.equal(result.storageError,true);assert.ok(result.notice);
  assert.equal(await changeReleaseNoticePreference(true,platform),false);
});


test('empty bundled announcement is valid absence and never modifies notice state', async () => {
  const bundled = fs.readFileSync(new URL('../../../assets/release-notice.json', import.meta.url), 'utf8');
  assert.equal(bundled.trim(), '');
  for (const text of ['', ' \n\t']) for (const platform of ['qt','web']) {
    assert.equal(parseNotice(text,version,platform),null);
    assert.deepEqual(planNotice(text,version,platform,state(),now),{notice:null,next:null,show:false});
  }
  let writes=0;
  const result=releaseNotice('',{getItem:()=>state(),setItem:()=>{writes++;}},version,now);
  assert.equal(result.show,false);assert.equal(result.notice,null);assert.equal(writes,0);
});
