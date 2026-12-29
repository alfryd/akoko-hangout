/* Akoko Hangout Service Worker — Offline shell, notification click routing & fresh Supabase sync */
const CACHE_NAME = "akoko-hangout-pwa-v2";
const STATIC_ASSETS = [
  "./",
  "./index.html",
  "./manifest.webmanifest",
  "./tailwindcss.min.js",
  "./supabase.min.js",
  "./supabase-sync.js",
  "./icons/icon-192.png",
  "./icons/icon-512.png",
  "./icons/apple-touch-icon.png"
];

self.addEventListener("install", event => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(cache => cache.addAll(STATIC_ASSETS))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k !== CACHE_NAME).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", event => {
  const req = event.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);

  // Never cache Supabase API / Realtime / Storage requests
  if (url.hostname.includes("supabase.co")) return;

  // Network-first for HTML navigation so updates show immediately
  if (req.mode === "navigate" || url.pathname.endsWith(".html") || url.pathname.endsWith("/")) {
    event.respondWith(
      fetch(req)
        .then(res => {
          const copy = res.clone();
          caches.open(CACHE_NAME).then(c => c.put("./index.html", copy));
          return res;
        })
        .catch(() => caches.match("./index.html"))
    );
    return;
  }

  // Cache-first for static app shell assets (fast launch on mobile LTE)
  if (url.origin === self.location.origin) {
    event.respondWith(
      caches.match(req).then(cached => cached || fetch(req).then(res => {
        if (res && res.status === 200) {
          const copy = res.clone();
          caches.open(CACHE_NAME).then(c => c.put(req, copy));
        }
        return res;
      }))
    );
  }
});

// Route clicks on OS/phone notifications straight to the right room or private DM
self.addEventListener("notificationclick", event => {
  event.notification.close();
  const data = event.notification.data || {};
  event.waitUntil(
    self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(clientList => {
      for (const client of clientList) {
        if ("focus" in client) {
          client.postMessage({ type: "open_chat_target", data });
          return client.focus();
        }
      }
      if (self.clients.openWindow) {
        const params = new URLSearchParams();
        if (data.kind) params.set("notify_kind", data.kind);
        if (data.targetId) params.set("notify_id", data.targetId);
        const qs = params.toString();
        return self.clients.openWindow(qs ? `./?${qs}` : "./");
      }
    })
  );
});
