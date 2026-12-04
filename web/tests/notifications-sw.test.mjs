import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import test from 'node:test';

function serviceWorker() {
  const handlers={},values=new Map(),shown=[],opened=[];
  const store={get:key=>request(values.get(key)),put:(value,key)=>{values.set(key,value);return request(key);}};
  let tx;
  function request(value){const r={result:value};setImmediate(()=>{r.onsuccess?.();setImmediate(()=>tx.oncomplete?.());});return r;}
  const db={createObjectStore(){},close(){},transaction(){tx={objectStore:()=>store};return tx;}};
  const indexedDB={open(){const r={result:db};setImmediate(()=>r.onsuccess?.());return r;}};
  const self={location:{origin:'https://example.test'},addEventListener:(name,fn)=>{handlers[name]=fn;},skipWaiting:async()=>{},
    clients:{claim:async()=>{},matchAll:async()=>[],openWindow:async url=>{opened.push(url);}},
    registration:{getNotifications:async()=>shown,showNotification:async(title,options)=>{shown.push({title,...options,close(){this.closed=true;}});}}};
  vm.runInNewContext(readFileSync(new URL('../src/notifications-sw.js',import.meta.url),'utf8'),{self,indexedDB,URL});
  const dispatch=async(name,data)=>{let pending;handlers[name]({...data,waitUntil:p=>{pending=p;}});await pending;};
  const identity=userId=>dispatch('message',{source:{url:'https://example.test/account/'},data:{type:'AUTH_CHANGED',userId}});
  return {shown,opened,dispatch,identity};
}
test('notifications are suppressed after logout or an account switch',async()=>{
  const sw=serviceWorker(),owner='00000000-0000-0000-0000-000000000001';
  const push=()=>sw.dispatch('push',{data:{json:()=>({userId:owner,kind:'reward',body:'Bonus',path:'/account/#checkin-card'})}});
  await sw.identity(owner);await push();assert.equal(sw.shown.length,1);
  assert.equal(sw.shown[0].renotify,true);
  await sw.identity(null);assert.equal(sw.shown[0].closed,true);await push();assert.equal(sw.shown.length,1);
  await sw.identity('00000000-0000-0000-0000-000000000002');await push();assert.equal(sw.shown.length,1);
});
test('push content cannot open an external website or a stale account notification',async()=>{
  const sw=serviceWorker(),owner='00000000-0000-0000-0000-000000000001';
  await sw.identity(owner);
  await sw.dispatch('push',{data:{json:()=>({userId:owner,path:'https://evil.test/',body:'Bad'})}});
  assert.equal(sw.shown.length,0);
  await sw.dispatch('notificationclick',{notification:{data:{userId:'other',path:'/account/'},close(){}}});
  assert.equal(sw.opened.length,0);
});
test('campaign push renders custom title and allows home path',async()=>{
  const sw=serviceWorker(),owner='00000000-0000-0000-0000-000000000001';
  await sw.identity(owner);
  await sw.dispatch('push',{data:{json:()=>({userId:owner,kind:'campaign',title:'Новинка ✨',body:'Смотрите сейчас',path:'/'})}});
  assert.equal(sw.shown.length,1);
  assert.equal(sw.shown[0].title,'Новинка ✨');
  assert.equal(sw.shown[0].data.path,'/');
});
