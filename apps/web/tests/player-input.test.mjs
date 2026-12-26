import test from 'node:test';
import assert from 'node:assert/strict';
import { releasePadPointer, clearPadPointers, upwardSwipe } from '../src/ui/player-input.js';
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
