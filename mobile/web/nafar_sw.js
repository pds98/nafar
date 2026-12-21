// NAFAR web app: opens without network once visited. Network first (a new build reaches testers
// at once), the last copy when there is no network. Only this site's own files; the API, the
// recitations and the saved downloads (Cache Storage "nafar-offline") are handled by the app.
const SHELL = 'nafar-shell-v1';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

self.addEventListener('fetch', (e) => {
  const r = e.request;
  if (r.method !== 'GET' || r.headers.has('range')) return;
  const url = new URL(r.url);
  if (url.origin !== self.location.origin) return;
  const page = r.mode === 'navigate';
  e.respondWith(
    fetch(r)
      .then((res) => {
        if (res.ok && res.type === 'basic') {
          const copy = res.clone();
          caches.open(SHELL).then((c) => c.put(page ? '/' : r, copy));
        }
        return res;
      })
      .catch(() =>
        caches.open(SHELL).then((c) => c.match(page ? '/' : r)).then((m) => m || Response.error())
      )
  );
});
