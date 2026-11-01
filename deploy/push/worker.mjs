import webpush from 'web-push';
import { statSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { setTimeout as sleep } from 'node:timers/promises';

const HEARTBEAT = '/tmp/web-push-heartbeat';
export function allowedEndpoint(value) {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && !url.username && !url.password && (!url.port || url.port === '443')
      && (['fcm.googleapis.com','updates.push.services.mozilla.com','web.push.apple.com'].includes(url.hostname)
        || /^[a-z0-9-]+\.notify\.windows\.com$/.test(url.hostname));
  } catch { return false; }
}

export function notificationPayload(job) {
  let path = '/account/#browser-notifications';
  let body = 'Уведомления DramaRU работают в этом браузере.';
  if (job.kind === 'reward') {
    path = '/account/#checkin-card'; body = 'Проверьте ежедневный бонус в профиле.';
  } else if (job.kind === 'continue') {
    const id = job.context?.drama_id;
    const episode = Number(job.context?.episode_number);
    if (!/^[a-f0-9-]{36}$/i.test(id ?? '') || !Number.isInteger(episode) || episode < 1) throw new Error('BAD_REMINDER_TARGET');
    path = `/watch/?id=${id}&ep=${episode}&resume=1`;
    body = 'Продолжите просмотр с того места, где остановились.';
  } else if (job.kind !== 'test') throw new Error('BAD_REMINDER_KIND');
  return {kind:job.kind,userId:job.user_id,path,body};
}

async function rpc(name, body = {}) {
  const response = await fetch(process.env.SUPABASE_URL + '/rest/v1/rpc/' + name, {
    method:'POST',signal:AbortSignal.timeout(20000),
    headers:{'Content-Type':'application/json',apikey:process.env.SUPABASE_SERVICE_ROLE_KEY,
      Authorization:'Bearer '+process.env.SUPABASE_SERVICE_ROLE_KEY},
    body:JSON.stringify(body),
  });
  if (!response.ok) throw new Error('RPC_'+response.status);
  const text = await response.text();
  return text ? JSON.parse(text) : null;
}

export async function processJob(job, {call=rpc, send=(...args) => webpush.sendNotification(...args)} = {}) {
  const finish = (success, code) => call('finish_web_push_job', {
    p_id:job.id,p_claim_token:job.claim_token,p_success:success,p_http_status:code,
  });
  if (!allowedEndpoint(job.endpoint)) { await finish(false,400); return; }
  let payload;
  try { payload = notificationPayload(job); } catch { await finish(false,400); return; }
  const ttl = Math.floor((new Date(job.expires_at)-Date.now())/1000);
  if (!Number.isFinite(ttl) || ttl <= 0) { await finish(false,400); return; }
  try {
    await send({endpoint:job.endpoint,keys:{p256dh:job.p256dh,auth:job.auth}},JSON.stringify(payload), {
      vapidDetails:{subject:process.env.WEB_PUSH_SUBJECT,publicKey:process.env.WEB_PUSH_PUBLIC_KEY,privateKey:process.env.WEB_PUSH_PRIVATE_KEY},
      contentEncoding:'aes128gcm',urgency:'normal',timeout:15000,
      TTL:Math.min(86400,ttl),
    });
  } catch (error) {
    const code = Number.isInteger(error.statusCode) ? error.statusCode : 0;
    await finish(false,code);
    console.warn(JSON.stringify({event:'push_failed',id:job.id,status:code}));
    return;
  }
  // A failed DB acknowledgement is retried via the lease, not by an immediate second send.
  await finish(true,201);
  console.log(JSON.stringify({event:'push_accepted',id:job.id}));
}

async function main() {
  if (process.argv.includes('--healthcheck')) {
    try { return Date.now()-statSync(HEARTBEAT).mtimeMs<180000 ? 0 : 1; } catch { return 1; }
  }
  let stopping = false;
  process.on('SIGTERM',() => { stopping = true; });
  process.on('SIGINT',() => { stopping = true; });
  while (!stopping) {
    try {
      if (process.env.WEB_PUSH_ENABLED === 'true') {
        if (!process.env.WEB_PUSH_PUBLIC_KEY || !process.env.WEB_PUSH_PRIVATE_KEY || !process.env.WEB_PUSH_SUBJECT) throw new Error('VAPID_NOT_CONFIGURED');
        await rpc('enqueue_web_push_reminders');
        for (let i=0;i<10 && !stopping;i++) {
          const jobs = await rpc('claim_web_push_jobs',{p_limit:1});
          if (!jobs?.length) break;
          await processJob(jobs[0]);
          writeFileSync(HEARTBEAT,'ok');
        }
      }
      writeFileSync(HEARTBEAT,'ok');
    } catch (error) {
      console.error(JSON.stringify({event:'push_cycle_failed',code:/^(RPC_\d+|VAPID_NOT_CONFIGURED)$/.test(error.message) ? error.message : error.name}));
    }
    for (let i=0;i<30 && !stopping;i++) await sleep(1000);
  }
  return 0;
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) process.exitCode = await main();
