import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import test from 'node:test';
import { parseHTML } from 'linkedom';
import { avatarUrl, checkinDays } from '../src/assets/js/account-model.js';

const WEB=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
const tick=async()=>{for(let i=0;i<12;i++)await new Promise(setImmediate);};
async function accountPage({walletError=false,claimError=null,deleteError=false}={}) {
  const {window,document}=parseHTML(`<html><body>${readFileSync(path.join(WEB,'src/pages/account.html'),'utf8')}</body></html>`);
  const user={id:'00000000-0000-0000-0000-000000000001',email:'viewer@example.invalid'};
  const state={walletError,claimError,deleteError,calls:[],coins:100,claimed:false,claimGate:null};
  for(const dialog of document.querySelectorAll('dialog')) {
    dialog.showModal=()=>{dialog.open=true;};dialog.close=()=>{dialog.open=false;};
  }
  window.SITE_CONFIG={ENABLE_COIN_WALLET:true,ENABLE_DAILY_REWARDS:true,WEB_PUSH_ENABLED:false,LEGAL_VERSIONS:{consent:'test-version'}};
  const api={
    auth:{getSession:async()=>({data:{session:{user}}}),getUser:async()=>({data:{user}}),signOut:async(options)=>{state.calls.push(['signout',options]);}},
    rpc:async(name,params)=>{
      state.calls.push([name,params]);
      if(name==='get_my_wallet')return state.walletError?{error:{message:'offline'}}:{data:{coins:state.coins,is_vip:false}};
      if(name==='get_checkin_status')return{data:{claimed_today:state.claimed,streak:state.claimed?1:0,rewards:[10,15,20,25,30,35,50],next_index:state.claimed?1:0,next_reward:10,next_claim_at:'2026-11-02T00:00:00Z'}};
      if(name==='get_my_consents')return{data:[]};
      if(name==='claim_daily_checkin'){
        if(state.claimGate)await state.claimGate;
        if(state.claimError){state.claimed=true;return{error:state.claimError};}
        state.coins=110;state.claimed=true;return{data:{coins:110,reward:10,streak:1}};
      }
      if(name==='delete_my_account' && state.deleteError)return{error:{message:'offline'}};
      return{data:null};
    },
    from:(table)=>({select(){return this;},order(){return this;},limit:async()=>({data:table==='payment_orders'
      ?[{id:'order',product_id:'vip_week',product_snapshot:{title:'Purchased title'},amount_kopecks:19900,status:'paid',created_at:'2026-11-01T00:00:00Z'}]
      :[{amount:10,reason:'checkin',created_at:'2026-11-01T00:00:00Z'}]})}),
  };
  window.supabase={createClient:()=>api};
  const location=new URL('https://example.test/account/');location.replace=url=>{state.redirect=url;};
  const context=vm.createContext({window,document,Node:window.Node,URL,URLSearchParams,location,console,setTimeout,clearTimeout});
  const modules=new Map();
  const load=file=>{if(!modules.has(file))modules.set(file,new vm.SourceTextModule(readFileSync(file,'utf8'),{context,identifier:file}));return modules.get(file);};
  const entry=load(path.join(WEB,'src/assets/js/account.js'));
  await entry.link((name,ref)=>load(path.resolve(path.dirname(ref.identifier),name)));
  await entry.evaluate();await tick();
  return {state,window,$:selector=>document.querySelector(selector)};
}

test('avatar mapping matches Flutter UTF-16 sums; reward cycles wrap correctly',()=>{
  assert.match(avatarUrl('00000000-0000-0000-0000-000000000000'),/avatar16\.png$/);
  assert.match(avatarUrl('😀'),/avatar09\.png$/);
  const rewards=[10,15,20,25,30,35,50];
  assert.equal(checkinDays({streak:7,claimed_today:true,rewards,next_index:0}).filter(d=>d.done).length,7);
  const next=checkinDays({streak:7,claimed_today:false,rewards,next_index:0});
  assert.equal(next.filter(d=>d.done).length,0);assert.equal(next[0].next,true);
});
test('profile shows identity, server balance, ledger and purchased title',async()=>{
  const p=await accountPage();
  assert.equal(p.$('#profile-id').textContent,'ID: 00000000');
  assert.match(p.$('#profile-avatar').getAttribute('src'),/avatar17\.png$/);
  assert.match(p.$('#coin-balance').textContent,/100/);
  assert.match(p.$('#coin-transactions').textContent,/Ежедневный бонус/);
  assert.match(p.$('#orders').textContent,/Purchased title/);
});
test('double click claims once and refreshes balance from the server',async()=>{
  const p=await accountPage();let resolve;
  p.state.claimGate=new Promise(r=>{resolve=r;});
  p.$('#checkin-claim').click();p.$('#checkin-claim').click();await tick();
  assert.equal(p.state.calls.filter(([name])=>name==='claim_daily_checkin').length,1);
  resolve();await tick();
  assert.match(p.$('#coin-balance').textContent,/110/);
  assert.equal(p.$('#checkin-claim').disabled,true);
});
test('a duplicate claim does not credit coins in the browser',async()=>{
  const p=await accountPage({claimError:{message:'ALREADY_CLAIMED'}});
  p.$('#checkin-claim').click();await tick();
  assert.match(p.$('#checkin-message').textContent,/уже получен/);
  assert.match(p.$('#coin-balance').textContent,/100/);
});
test('wallet failures show an unknown balance and recover on refresh',async()=>{
  const p=await accountPage({walletError:true});
  assert.equal(p.$('#coin-balance').textContent,'—');assert.equal(p.$('#vip-action').hidden,true);
  p.state.walletError=false;p.$('#account-refresh').click();await tick();
  assert.match(p.$('#coin-balance').textContent,/100/);assert.equal(p.$('#vip-action').hidden,false);
});
test('withdrawal requires confirmation, records withdrawal before delete, and preserves retry state',async()=>{
  const p=await accountPage({deleteError:true});
  p.$('#withdraw-open').click();p.$('#delete-submit').click();await tick();
  assert.equal(p.state.calls.filter(([name])=>name==='delete_my_account').length,0);
  p.$('#delete-confirm').checked=true;p.$('#delete-confirm').dispatchEvent(new p.window.Event('change'));
  p.$('#delete-submit').click();await tick();
  const actions=p.state.calls.filter(([name])=>['record_consent','delete_my_account','signout'].includes(name));
  assert.equal(actions[0][0],'record_consent');assert.equal(actions[0][1].p_granted,false);assert.equal(actions[1][0],'delete_my_account');
  assert.match(p.$('#delete-error').textContent,/Согласие отозвано/);
  p.state.deleteError=false;p.$('#delete-submit').click();await tick();
  assert.equal(p.state.calls.filter(([name])=>name==='record_consent').length,1);
  assert.equal(p.$('#deleted').hidden,false);
});
test('signout waits for confirmation and affects only this browser',async()=>{
  const p=await accountPage();p.$('#signout').click();await tick();
  assert.equal(p.state.calls.filter(([name])=>name==='signout').length,0);
  p.$('#signout-confirm').click();await tick();
  assert.equal(p.state.calls.find(([name])=>name==='signout')[1].scope,'local');
  assert.equal(p.state.redirect,'/account/');
});
