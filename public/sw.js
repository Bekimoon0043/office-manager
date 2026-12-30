// Luxurycon service worker. Its only job is to show a notification that something is waiting
// in the inbox. Nothing is cached, so the app never shows stale records. The message is a
// generic line: details are read in the app after signing in.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

self.addEventListener('push', (event) => {
  let data = {};
  try { data = event.data ? event.data.json() : {}; } catch { data = {}; }
  const title = typeof data.title === 'string' ? data.title : 'Luxurycon';
  const body = typeof data.body === 'string' ? data.body : 'Something is waiting for you.';
  event.waitUntil(self.registration.showNotification(title, { body, tag: data.tag || undefined, icon: '/brand/icon-192.png', data: { url: '/inbox' } }));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const client of all) {
      if ('focus' in client) { await client.navigate('/inbox').catch(() => {}); return client.focus(); }
    }
    return self.clients.openWindow('/inbox');
  })());
});
