// Browser notifications are opt-in and bound to the currently signed-in account.
const element = (id) => document.getElementById(id);
const supported = () => typeof navigator !== 'undefined' && typeof window !== 'undefined'
  && window.isSecureContext && 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;
let identityVersion = 0;

export async function syncPushIdentity(userId) {
  if (!supported()) return;
  const version = ++identityVersion;
  navigator.serviceWorker.controller?.postMessage({type:'AUTH_CHANGED', userId:userId ?? null});
  const registration = await navigator.serviceWorker.getRegistration('/');
  if (version !== identityVersion) return;
  registration?.active?.postMessage({type:'AUTH_CHANGED', userId:userId ?? null});
  if (!userId) await (await registration?.pushManager.getSubscription())?.unsubscribe();
}

export async function disableBrowserPush(client, isCurrent = () => true) {
  if (!supported()) return;
  if (!isCurrent()) return;
  const version = ++identityVersion;
  navigator.serviceWorker.controller?.postMessage({type:'AUTH_CHANGED',userId:null});
  const registration = await navigator.serviceWorker.getRegistration('/');
  if (!isCurrent() || version !== identityVersion) return;
  registration?.active?.postMessage({type:'AUTH_CHANGED',userId:null});
  const subscription = await registration?.pushManager.getSubscription();
  if (!subscription) return;
  try { await client.rpc('remove_web_push_subscription', {p_endpoint:subscription.endpoint}); }
  finally { await subscription.unsubscribe(); }
}

function publicKeyBytes(value) {
  const raw = atob(value.replace(/-/g,'+').replace(/_/g,'/') + '='.repeat((4-value.length%4)%4));
  return Uint8Array.from(raw, ch => ch.charCodeAt(0));
}

export async function initBrowserPush({user,config,client,isCurrent}) {
  const card = element('browser-notifications');
  const shortcut = element('notifications-shortcut');
  card.hidden = shortcut.hidden = config.WEB_PUSH_ENABLED !== true;
  if (card.hidden) return;
  const state = element('push-state'), message = element('push-message');
  const enable = element('push-enable'), disable = element('push-disable'), form = element('push-preferences');
  form.hidden = disable.hidden = true;
  if (!supported()) {
    state.textContent = 'Этот браузер не поддерживает push-уведомления. Откройте сайт в совместимом браузере; на iPhone — с экрана «Домой».';
    enable.hidden = true;
    return;
  }
  let registration, subscription = null, busy = false;
  const call = async (name, params) => {
    const {data,error} = await client.rpc(name,params);
    if (error) throw error;
    return data;
  };
  function status(active) {
    if (!isCurrent()) return;
    const denied = Notification.permission === 'denied';
    state.textContent = active ? 'Уведомления включены в этом браузере.'
      : denied ? 'Уведомления заблокированы. Разрешите их в настройках сайта в браузере.' : 'Уведомления выключены.';
    enable.hidden = active || denied;
    form.hidden = disable.hidden = !active;
  }
  function controls(value) {
    busy = value;
    for (const id of ['push-enable','push-disable','push-save','push-test','push-rewards','push-time','push-continue','push-recommendations']) element(id).disabled = value;
  }
  function apply(prefs) {
    element('push-rewards').checked = Boolean(prefs.rewards_enabled);
    element('push-continue').checked = Boolean(prefs.continue_enabled);
    element('push-recommendations').checked = prefs.recommendations_enabled !== false;
    element('push-time').value = prefs.reward_time || '20:00';
  }
  apply({rewards_enabled:true,continue_enabled:true,recommendations_enabled:true,reward_time:'20:00'});
  async function save() {
    if (!subscription) throw new Error('SUBSCRIPTION_NOT_FOUND');
    const data = subscription.toJSON();
    const prefs = await call('save_web_push_subscription', {
      p_endpoint:data.endpoint,p_p256dh:data.keys.p256dh,p_auth:data.keys.auth,
      p_rewards:Boolean(element('push-rewards').checked),p_continue:Boolean(element('push-continue').checked),
      p_recommendations:Boolean(element('push-recommendations').checked),
      p_reward_time:element('push-time').value,p_timezone:Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC',
    });
    if (isCurrent()) apply(prefs);
  }
  controls(true);
  try {
    registration = await navigator.serviceWorker.register('/notifications-sw.js',{scope:'/',updateViaCache:'none'});
    let timeout;
    try {
      await Promise.race([navigator.serviceWorker.ready,new Promise((_,reject) => { timeout = setTimeout(() => reject(new Error('WORKER_TIMEOUT')),15000); })]);
    } finally { clearTimeout(timeout); }
    if (!isCurrent()) return;
    registration.active?.postMessage({type:'AUTH_CHANGED',userId:user.id});
    subscription = await registration.pushManager.getSubscription();
    if (subscription) {
      const prefs = await call('get_web_push_preferences',{p_endpoint:subscription.endpoint});
      if (!isCurrent()) return;
      if (prefs) apply(prefs);
      else { await subscription.unsubscribe(); subscription = null; }
    }
    status(Boolean(subscription));
  } catch {
    if (isCurrent()) { state.textContent = 'Не удалось проверить настройки уведомлений. Нажмите «Обновить».'; enable.hidden = true; }
  } finally { if (isCurrent()) controls(false); }

  enable.onclick = async () => {
    if (busy || !isCurrent()) return;
    controls(true); message.textContent = 'Разрешите уведомления в запросе браузера. Если запрос не появился, проверьте разрешение в настройках сайта.';
    try {
      let permissionTimer, permission;
      try {
        permission = await Promise.race([Notification.requestPermission(),new Promise((_,reject) => {
          permissionTimer = setTimeout(() => reject(new Error('PERMISSION_TIMEOUT')),30000);
        })]);
      } finally { clearTimeout(permissionTimer); }
      if (!isCurrent()) return;
      if (permission !== 'granted') {
        status(false);
        message.textContent = 'Разрешение не получено. Проверьте настройки уведомлений для этого сайта в браузере.';
        return;
      }
      subscription = await registration.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:publicKeyBytes(config.WEB_PUSH_PUBLIC_KEY)});
      if (!isCurrent()) { await subscription.unsubscribe(); return; }
      apply({rewards_enabled:true,continue_enabled:true,recommendations_enabled:true,reward_time:element('push-time').value || '20:00'});
      try { await save(); }
      catch (error) { await subscription.unsubscribe(); subscription = null; throw error; }
      if (isCurrent()) {
        registration.active?.postMessage({type:'AUTH_CHANGED',userId:user.id});
        status(true); message.textContent = 'Все уведомления включены. Ниже можно отключить лишние типы.';
      }
    } catch (error) {
      if (isCurrent()) message.textContent = error.message === 'PERMISSION_TIMEOUT'
        ? 'Браузер не ответил на запрос. Разрешите уведомления в настройках сайта и попробуйте снова. Если вы открыли сайт внутри другого приложения, используйте обычный браузер.'
        : 'Не удалось включить уведомления. Проверьте разрешения браузера и соединение.';
    } finally { if (isCurrent()) controls(false); }
  };
  form.onsubmit = async event => {
    event.preventDefault();
    if (busy || !isCurrent()) return;
    controls(true); message.textContent = 'Сохраняем…';
    try { await save(); if (isCurrent()) message.textContent = 'Настройки сохранены.'; }
    catch { if (isCurrent()) message.textContent = 'Не удалось сохранить настройки. Попробуйте ещё раз.'; }
    finally { if (isCurrent()) controls(false); }
  };
  disable.onclick = async () => {
    if (busy || !isCurrent()) return;
    controls(true);
    try {
      await disableBrowserPush(client,isCurrent);
      subscription = null;
      if (isCurrent()) { status(false); message.textContent = 'Уведомления отключены в этом браузере.'; }
    } catch { if (isCurrent()) message.textContent = 'Не удалось полностью отключить уведомления. Попробуйте ещё раз.'; }
    finally { if (isCurrent()) controls(false); }
  };
  element('push-test').onclick = async () => {
    if (busy || !subscription || !isCurrent()) return;
    controls(true);
    try {
      await call('request_web_push_test',{p_endpoint:subscription.endpoint});
      if (isCurrent()) message.textContent = 'Проверочное уведомление запрошено. Оно может появиться в течение минуты.';
    } catch (error) {
      if (isCurrent()) message.textContent = error.message?.includes('TOO_MANY_REQUESTS')
        ? 'Подождите минуту перед повторной проверкой.' : 'Не удалось отправить уведомление. Попробуйте ещё раз.';
    } finally { if (isCurrent()) controls(false); }
  };
}
