// Local Supabase + Mailpit only; no email is sent to an external mailbox.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';

const config=JSON.parse(readFileSync(new URL('../../app/env/local.json',import.meta.url),'utf8'));
assert.equal(config.SUPABASE_URL,'http://127.0.0.1:54321');
const api=config.SUPABASE_URL+'/auth/v1';
const mail='http://127.0.0.1:54324/api/v1';
const email=`registration-${randomUUID()}@example.invalid`;
const messageIds=[];
const query=sql=>execFileSync('docker',['exec','-i','supabase_db_phim-ngan-ai',
  'psql','-U','postgres','-d','postgres','-X','-At','-v','ON_ERROR_STOP=1'],
  {input:sql,encoding:'utf8'}).trim();

async function auth(path,body,token) {
  const response=await fetch(api+path,{method:'POST',headers:{
    apikey:config.SUPABASE_ANON_KEY,'Content-Type':'application/json',
    ...(token?{Authorization:`Bearer ${token}`}:{})},
    ...(body?{body:JSON.stringify(body)}:{})});
  const result=await response.json().catch(()=>({}));
  assert.ok(response.ok,`${path}: HTTP ${response.status} ${result.error_code??''}`);
  return result;
}

async function code() {
  for(let attempt=0;attempt<40;attempt++) {
    const response=await fetch(mail+'/search?query='+encodeURIComponent(`to:"${email}"`));
    const {messages=[]}=await response.json();
    const fresh=messages.find(message=>!messageIds.includes(message.ID));
    if(fresh) {
      messageIds.push(fresh.ID);
      const message=await (await fetch(mail+'/message/'+fresh.ID)).json();
      const match=message.Text.match(/\b(\d{6})\b/);
      if(match)return match[1];
    }
    await new Promise(resolve=>setTimeout(resolve,250));
  }
  throw new Error('Local OTP message did not arrive');
}

try {
  await auth('/otp',{email,create_user:true});
  const first=await auth('/verify',{email,token:await code(),type:'email'});
  assert.equal(first.user.email,email);
  assert.ok(first.user.email_confirmed_at);
  assert.equal(first.user.is_anonymous,false);
  await auth('/logout?scope=local',null,first.access_token);
  assert.equal(query(`select count(*) from auth.users where email='${email}';`),'1');
  await new Promise(resolve=>setTimeout(resolve,1200));
  await auth('/otp',{email,create_user:true});
  const second=await auth('/verify',{email,token:await code(),type:'email'});
  assert.equal(second.user.id,first.user.id);
  assert.equal(query(`select count(*) from auth.users where email='${email}';`),'1');
  console.log('PASS: new email registers with OTP; logout preserves it; another OTP opens the same account');
} finally {
  query(`delete from auth.users where email='${email}';`);
  for(const id of messageIds) await fetch(mail+'/messages',{method:'DELETE',
    headers:{'Content-Type':'application/json'},body:JSON.stringify({IDs:[id]})});
}
