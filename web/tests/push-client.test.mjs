import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import test from 'node:test';
import {parseHTML} from 'linkedom';

async function browserPush({permission='granted',permissionPending=false}={}) {
  const {window,document}=parseHTML(`<html><body>${readFileSync(new URL('../src/pages/account.html',import.meta.url),'utf8')}</body></html>`);
  const state={permission,requests:0,subscriptions:0,unsubscribed:0,calls:[],identities:[],current:true,sub:null,preferences:null};
  const registration={active:{postMessage:data=>state.identities.push(data.userId)},pushManager:{
    getSubscription:async()=>state.sub,
    subscribe:async()=>{state.subscriptions++;state.sub={endpoint:'https://fcm.googleapis.com/wp/test',
      toJSON:()=>({endpoint:'https://fcm.googleapis.com/wp/test',keys:{p256dh:'A'.repeat(87),auth:'B'.repeat(22)}}),
      unsubscribe:async()=>{state.unsubscribed++;state.sub=null;return true;}};return state.sub;},
  }};
  const serviceWorker={controller:registration.active,register:async()=>registration,ready:Promise.resolve(registration),getRegistration:async()=>registration};
  const Notification={permission:'default',requestPermission:async()=>{state.requests++;if(permissionPending)return new Promise(()=>{});Notification.permission=state.permission;return state.permission;}};
  window.isSecureContext=true;window.PushManager={};window.Notification=Notification;
  const context=vm.createContext({window,document,navigator:{serviceWorker},Notification,Intl,atob,
    setTimeout:(fn,ms)=>setTimeout(fn,permissionPending && ms===30000 ? 0 : ms),clearTimeout});
  const entry=new vm.SourceTextModule(readFileSync(new URL('../src/assets/js/push-client.js',import.meta.url),'utf8'),{context});
  await entry.link(()=>{});await entry.evaluate();
  const client={rpc:async(name,args)=>{
    state.calls.push([name,args]);
    if(name==='save_web_push_subscription')return{data:{rewards_enabled:args.p_rewards,continue_enabled:args.p_continue,recommendations_enabled:args.p_recommendations,reward_time:args.p_reward_time}};
    return{data:state.preferences};
  }};
  await entry.namespace.initBrowserPush({user:{id:'00000000-0000-0000-0000-000000000001'},config:{WEB_PUSH_ENABLED:true,WEB_PUSH_PUBLIC_KEY:'A'.repeat(87)},client,isCurrent:()=>state.current});
  return{state,registration,serviceWorker,api:entry.namespace,$:id=>document.getElementById(id)};
}
test('permission is requested only on click; denial does not register a server subscription',async()=>{
  const p=await browserPush({permission:'denied'});assert.equal(p.state.requests,0);
  await p.$('push-enable').onclick();assert.equal(p.state.requests,1);assert.equal(p.state.subscriptions,0);
  assert.equal(p.state.calls.length,0);assert.match(p.$('push-state').textContent,/заблокированы/);
});
test('an unanswered permission request restores controls without subscribing',async()=>{
  const p=await browserPush({permissionPending:true});await p.$('push-enable').onclick();
  assert.equal(p.$('push-enable').disabled,false);assert.equal(p.state.subscriptions,0);
  assert.match(p.$('push-message').textContent,/Браузер не ответил/);
});
test('enable, disable and re-enable restore the active account identity',async()=>{
  const p=await browserPush();await p.$('push-enable').onclick();
  assert.equal(p.$('push-preferences').hidden,false);
  assert.equal(p.state.calls[0][1].p_rewards,true);
  assert.equal(p.state.calls[0][1].p_continue,true);
  assert.equal(p.state.calls[0][1].p_recommendations,true);
  await p.$('push-disable').onclick();assert.equal(p.state.unsubscribed,1);
  assert.equal(p.state.identities.at(-1),null);
  await p.$('push-enable').onclick();assert.equal(p.state.identities.at(-1),'00000000-0000-0000-0000-000000000001');
  assert.equal(p.state.subscriptions,2);assert.equal(p.$('push-preferences').hidden,false);
});
test('a slow identity lookup cannot restore the previous user after logout',async()=>{
  const p=await browserPush();let resolve;
  p.serviceWorker.getRegistration=()=>new Promise(r=>{resolve=r;});
  const pending=p.api.syncPushIdentity('00000000-0000-0000-0000-000000000001');
  p.serviceWorker.getRegistration=async()=>p.registration;
  await p.api.syncPushIdentity(null);resolve(p.registration);await pending;
  assert.equal(p.state.identities.at(-1),null);
});
test('account switch during subscribe does not save the old subscription',async()=>{
  const p=await browserPush();const subscribe=p.registration.pushManager.subscribe;
  p.registration.pushManager.subscribe=async()=>{const sub=await subscribe();p.state.current=false;return sub;};
  await p.$('push-enable').onclick();assert.equal(p.state.unsubscribed,1);assert.equal(p.state.calls.length,0);
});
