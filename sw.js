// Keeps the app itself available offline. Manual data is cached by the app in IndexedDB.
const VERSION = 'garage-v1';
const SHELL = ['./', 'index.html', 'app.js', 'config.js', 'manifest.webmanifest', 'icons/icon-192.png', 'icons/icon-512.png',
  'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.120.0/dist/umd/supabase.js'];
self.addEventListener('install', e => { e.waitUntil(caches.open(VERSION).then(c => c.addAll(SHELL)).then(() => self.skipWaiting())) });
self.addEventListener('activate', e => { e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== VERSION).map(k => caches.delete(k)))).then(() => self.clients.claim())) });
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET') return;
  if (u.hostname.endsWith('supabase.co') || u.hostname.endsWith('supabase.in')) return;   // never cache private data here
  const own = u.origin === location.origin;
  const cdn = /(^|\.)(jsdelivr\.net|cloudflare\.com|googleapis\.com|gstatic\.com)$/.test(u.hostname);
  if (!own && !cdn) return;
  if (own) {
    // App files: try the network first so updates arrive, fall back to the saved copy offline.
    e.respondWith(fetch(e.request).then(r => { if (r.ok) { const c = r.clone(); caches.open(VERSION).then(x => x.put(e.request, c)) } return r })
      .catch(() => caches.match(e.request).then(r => r || caches.match('index.html'))));
  } else {
    // Pinned libraries and fonts: saved copy first.
    e.respondWith(caches.match(e.request).then(r => r || fetch(e.request).then(res => { if (res.ok || res.type === 'opaque') { const c = res.clone(); caches.open(VERSION).then(x => x.put(e.request, c)) } return res })));
  }
});
