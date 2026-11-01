import assert from 'node:assert/strict';
import test from 'node:test';
import {allowedEndpoint,notificationPayload,processJob} from './worker.mjs';
const job={id:'job',claim_token:'lease',kind:'continue',user_id:'owner',endpoint:'https://fcm.googleapis.com/wp/example',
  p256dh:'public',auth:'auth',expires_at:new Date(Date.now()+60000).toISOString(),
  context:{drama_id:'00000000-0000-0000-0000-000000000001',episode_number:2,title:'Private viewing title'}};
test('push endpoints exclude local services, credentials and lookalike domains',()=>{
  assert.equal(allowedEndpoint(job.endpoint),true);
  assert.equal(allowedEndpoint('https://web.push.apple.com/example'),true);
  for(const endpoint of ['http://127.0.0.1/','https://fcm.googleapis.com.evil.test/x','https://fcm.googleapis.com@127.0.0.1/','https://fcm.googleapis.com:8443/x'])assert.equal(allowedEndpoint(endpoint),false);
});
test('lock-screen payload contains no series title and uses a local route',()=>{
  const payload=notificationPayload(job);
  assert.ok(payload.path.startsWith('/watch/'));assert.match(payload.path,/resume=1/);
  assert.ok(!JSON.stringify(payload).includes(job.context.title));
});
test('expired subscriptions are reported for removal; network failures are retryable',async()=>{
  for(const code of [410,0,429]) {
    let recorded;
    await processJob(job,{send:async()=>{throw Object.assign(new Error('private endpoint detail'),{statusCode:code});},call:async(_name,data)=>{recorded=data;}});
    assert.equal(recorded.p_success,false);assert.equal(recorded.p_http_status,code);
  }
});
test('a failed database acknowledgement never triggers an immediate duplicate delivery',async()=>{
  let sent=0;
  await assert.rejects(processJob(job,{send:async()=>{sent++;},call:async()=>{throw new Error('offline');}}));
  assert.equal(sent,1);
});
