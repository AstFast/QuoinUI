import test from 'node:test';
import assert from 'node:assert/strict';
import { releasePadPointer, clearPadPointers, upwardSwipe, rotatedKey, rotatedPadMap, blocksGameKey, gameInputAllowed } from '../src/ui/player-input.js';
test('upward bar swipe rejects horizontal moves, taps and other pointers',()=>{
  const start={id:1,x:50,y:100};
  assert(upwardSwipe(start,{pointerId:1,clientX:55,clientY:70}));
  for(const point of [{pointerId:1,clientX:90,clientY:70},{pointerId:1,clientX:50,clientY:99},{pointerId:2,clientX:50,clientY:10}]) assert(!upwardSwipe(start,point));
});
test('pointer up, cancellation and lost capture release a hold exactly once',()=>{
  const held=new Map([[1,{code:42}]]),released=[];
  for(let i=0;i<3;++i)releasePadPointer(held,1,code=>released.push(code));
  assert.deepEqual(released,[42]);assert.equal(held.size,0);
});
test('layout changes release each pointer ownership without clearing other input sources',()=>{
  const held=new Map([[1,{code:42}],[2,{code:42}],[3,{code:null}]]);
  let count=3; // Two touch pointers plus an independent keyboard hold.
  clearPadPointers(held,()=>count--);
  assert.equal(count,1);assert.equal(held.size,0);
});

test('direction keys invert clockwise rotations; other controls keep their configured meaning',()=>{
  const dirs=[0xe031,0xe034,0xe032,0xe033];
  for(const angle of [0,90,180,270]) {
    for(let i=0;i<4;i++) assert.equal(rotatedKey(dirs[i],angle),dirs[(i-angle/90+4)%4]);
    for(const code of [null,0xe035,0xe036,0xe037,0xe030,0xe023,0xe025,0xe027,0xe029]) assert.equal(rotatedKey(code,angle),code);
  }
  assert.equal(rotatedKey(0xe031,-90),0xe034);
  assert.deepEqual(rotatedPadMap({up:0xe031,ok:0xe035,left:0xe023},90),{up:0xe033,ok:0xe035,left:0xe023});
});
test('game toolbar focus permits gameplay but preserves native activation and text fields',()=>{
  const button={tagName:'BUTTON',closest:s=>s.includes('input, select')?null:s.includes('button, a')?{}:s.includes('.player-bar')?{}:null};
  assert.equal(blocksGameKey(button,'ArrowUp'),false);
  assert.equal(blocksGameKey(button,'w'),false);
  assert.equal(blocksGameKey(button,'Enter'),true);
  assert.equal(blocksGameKey(button,' '),true);
  assert.equal(blocksGameKey({tagName:'INPUT'},'ArrowUp'),true);
  assert.equal(blocksGameKey({isContentEditable:true},'w'),true);
  assert.equal(blocksGameKey(null,'ArrowUp'),false);
});

test('input polling stays blocked behind dialogs, blur, pause and navigation',()=>{
 const active={running:true,view:'play',paused:false,modal:false,hidden:false,focused:true};
 assert(gameInputAllowed(active));
 for(const override of [{running:false},{view:'library'},{paused:true},{modal:true},{hidden:true},{focused:false}])assert(!gameInputAllowed({...active,...override}));
});
