// Push-only service worker: no fetch handler, no page or authentication-token cache.
const DB_NAME = 'dramaru-notification-account';
function accountStore(mode, action) {
  return new Promise((resolve,reject) => {
    const request = indexedDB.open(DB_NAME,1);
    request.onupgradeneeded = () => request.result.createObjectStore('identity');
    request.onerror = () => reject(request.error);
    request.onsuccess = () => {
      const db = request.result, tx = db.transaction('identity',mode);
      const result = action(tx.objectStore('identity'));
      let value;
      result.onsuccess = () => { value = result.result; };
      tx.oncomplete = () => { db.close(); resolve(value); };
      tx.onerror = () => { db.close(); reject(tx.error); };
    };
  });
}
self.addEventListener('install',event => event.waitUntil(self.skipWaiting()));
self.addEventListener('activate',event => event.waitUntil(self.clients.claim()));
self.addEventListener('message',event => {
  if (event.data?.type !== 'AUTH_CHANGED' || !event.source?.url || new URL(event.source.url).origin !== self.location.origin) return;
  const userId = event.data.userId;
  if (userId !== null && !/^[a-f0-9-]{36}$/i.test(userId ?? '')) return;
  event.waitUntil((async () => {
    await accountStore('readwrite',store => store.put(userId,'user'));
    const shown = await self.registration.getNotifications();
    shown.filter(n => n.data?.userId !== userId).forEach(n => n.close());
  })());
});
self.addEventListener('push',event => event.waitUntil((async () => {
  let data;
  try { data = event.data.json(); } catch { return; }
  const userId = await accountStore('readonly',store => store.get('user'));
  if (!userId || userId !== data.userId) return;
  let target;
  try { target = new URL(data.path,self.location.origin); } catch { return; }
  if (target.origin !== self.location.origin || !['/','/account/','/watch/','/my/','/drama/'].includes(target.pathname)) return;
  const title = String(data.title ?? '').trim().slice(0,120) || 'DramaRU';
  await self.registration.showNotification(title, {
    body:String(data.body ?? '').slice(0,240),icon:'/assets/img/icon-192.png',badge:'/assets/img/icon-64.png',
    // A later daily reminder or an explicit re-test must alert even if the old card remains.
    tag:`dramaru-${data.kind}`, renotify:true, data:{userId,path:target.pathname+target.search+target.hash},
  });
})()));
self.addEventListener('notificationclick',event => {
  event.notification.close();
  event.waitUntil((async () => {
    const userId = await accountStore('readonly',store => store.get('user'));
    if (!userId || userId !== event.notification.data?.userId) return;
    const target = new URL(event.notification.data.path,self.location.origin);
    if (target.origin !== self.location.origin) return;
    const windows = await self.clients.matchAll({type:'window',includeUncontrolled:true});
    const existing = windows.find(client => new URL(client.url).origin === self.location.origin);
    if (existing) { await existing.navigate(target.href); await existing.focus(); }
    else await self.clients.openWindow(target.href);
  })());
});
