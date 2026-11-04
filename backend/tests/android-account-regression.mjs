// Runs only on the named local Android test emulator, with disposable fixtures.
import assert from 'node:assert/strict';
import {execFileSync,spawn} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import {mkdtemp,readFile,rm,writeFile} from 'node:fs/promises';
import {tmpdir,homedir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createClient} from '@supabase/supabase-js';

const root=fileURLToPath(new URL('../',import.meta.url));
const app=fileURLToPath(new URL('../../app/',import.meta.url));
const device=process.env.ANDROID_TEST_DEVICE||'emulator-5554';
assert.match(device,/^emulator-\d+$/);
const adb=join(homedir(),'Library/Android/sdk/platform-tools/adb');
assert.match(execFileSync(adb,['-s',device,'emu','avd','name'],{encoding:'utf8'}),/^dramaru_test\r?\n/);
const output=execFileSync(join(root,'node_modules/.bin/supabase'),['status','-o','env'],
  {cwd:root,encoding:'utf8',stdio:['ignore','pipe','pipe']});
const env=name=>output.match(new RegExp('^'+name+'="?([^"\\n]*)"?$','m'))?.[1];
assert.equal(env('API_URL'),'http://127.0.0.1:54321');
const service=createClient(env('API_URL'),env('SERVICE_ROLE_KEY'),
  {auth:{persistSession:false,autoRefreshToken:false}});
const checked=async request=>{const {data,error}=await request;if(error)throw new Error(error.message);return data;};
const fixture=randomUUID(),episode=randomUUID();
const email=`android-regression-${fixture}@example.invalid`;
const title=`[TEST] Android account ${fixture.slice(0,8)}`;
const directory=await mkdtemp(join(tmpdir(),'dramaru-android-accounts-'));
const users=new Set();
const started=Date.now();
let passed=false;
try {
  const samples=await checked(service.from('episodes')
    .select('video_url,video_path,cover_url,duration_seconds,width,height').limit(1));
  assert.equal(samples.length,1);
  await checked(service.from('dramas').insert({id:fixture,title,is_published:true,
    age_rating:16,free_episodes:0,episode_price:10,cover_url:samples[0].cover_url}));
  await checked(service.from('episodes').insert({...samples[0],id:episode,drama_id:fixture,episode_number:1}));
  const config=JSON.parse(await readFile(join(app,'env/local-android.json'),'utf8'));
  assert.equal(config.SUPABASE_URL,'http://10.0.2.2:54321');
  await writeFile(join(directory,'env.json'),JSON.stringify({...config,
    ENABLE_PURCHASES:'false',REGRESSION_EMAIL:email,REGRESSION_TITLE:title,REGRESSION_DRAMA:fixture}),{mode:0o600});
  // This emulator is dedicated to tests; start without old test sessions.
  const installed=execFileSync(adb,['-s',device,'shell','pm','list','packages','com.dramaru.app'],{encoding:'utf8'});
  if(installed.includes('package:com.dramaru.app'))execFileSync(adb,['-s',device,'shell','pm','clear','com.dramaru.app'],{stdio:'pipe'});
  const code=await new Promise((resolve,reject)=>{
    const child=spawn('flutter',['test','integration_test/android_account_regression_test.dart',
      '-d',device,`--dart-define-from-file=${join(directory,'env.json')}`],
      {cwd:app,env:process.env,stdio:['ignore','pipe','inherit']});
    let recent='';
    child.stdout.on('data',chunk=>{
      process.stdout.write(chunk);
      recent=(recent+chunk.toString()).slice(-8192);
      for(const match of recent.matchAll(/ANDROID_REGRESSION_USER=([0-9a-f-]{36})/g))users.add(match[1]);
    });
    child.on('error',reject);child.on('close',resolve);
  });
  assert.equal(code,0,'Android account regression failed');
  const entries=await checked(service.from('coin_transactions').select('user_id,amount')
    .eq('reason','unlock').eq('ref',fixture));
  assert.equal(entries.length,1,'one unlock debit');
  assert.equal(entries[0].amount,-10);
  const {user}=await checked(service.auth.admin.getUserById(entries[0].user_id));
  assert.equal(user.email,email);
  assert.equal(user.is_anonymous,false);
  passed=true;
  console.log('PASS: Android UI and server ledger confirm retained account and exactly one debit.');
} finally {
  await checked(service.from('dramas').delete().eq('id',fixture));
  // Include the exact new email if the UI failed before printing its UUID.
  const ownIds=execFileSync('docker',['exec','-i','supabase_db_phim-ngan-ai','psql',
    '-U','postgres','-d','postgres','-X','-At'],
    {input:`select id from auth.users where email='${email}';`,encoding:'utf8'}).trim();
  for(const id of ownIds.split('\n'))if(/^[0-9a-f-]{36}$/.test(id))users.add(id);
  for(const id of users) {
    const result=await service.auth.admin.getUserById(id);
    const user=result.data?.user;
    if(user&&(user.email===email||(user.is_anonymous&&Date.parse(user.created_at)>=started-1000))) {
      await checked(service.auth.admin.deleteUser(id));
    }
  }
  const response=await fetch('http://127.0.0.1:54324/api/v1/search?query='+encodeURIComponent(`to:"${email}"`));
  const {messages=[]}=await response.json();
  if(messages.length)await fetch('http://127.0.0.1:54324/api/v1/messages',{method:'DELETE',
    headers:{'Content-Type':'application/json'},body:JSON.stringify({IDs:messages.map(m=>m.ID)})});
  await rm(directory,{recursive:true,force:true});
  console.log('Removed only disposable local test users, drama, messages and credentials.');
}
if(passed)console.log('PASS: Android account regressions complete.');
