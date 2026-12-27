const CACHE_NAME = "all-in-one-shell-v135";;;;
const APP_SHELL = [
  "./",
  "./index.html",
  "./login.html",
  "./committee-login.html",
  "./member-login.html",
  "./member-dashboard.html",
  "./admin-login.html",
  "./customer.html",
  "./restaurant-order.html",
  "./rider.html",
  "./shop.html",
  "./manifest.webmanifest",
  "./icons/app-icon.svg",
  "./icons/app-icon.png"
];

// Cache each available shell file independently. A missing optional file must
// never prevent the PWA from installing or updating on iPhone/iPad.
self.addEventListener("install", event => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE_NAME);
    await Promise.allSettled(APP_SHELL.map(async path => {
      try {
        const response = await fetch(path, { cache: "reload" });
        if (response && response.ok) await cache.put(path, response);
      } catch (_) {}
    }));
    await self.skipWaiting();
  })());
});

self.addEventListener("activate", event => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys
      .filter(key => key.startsWith("all-in-one-shell-") && key !== CACHE_NAME)
      .map(key => caches.delete(key)));
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  if (request.mode === "navigate") {
    event.respondWith((async () => {
      try {
        const response = await fetch(request, { cache: "no-store" });
        if (response && response.ok) {
          const cache = await caches.open(CACHE_NAME);
          cache.put(request, response.clone()).catch(() => {});
        }
        return response;
      } catch (_) {
        return (await caches.match(request)) ||
          (await caches.match(new URL("./login.html", self.location.href).href)) ||
          Response.error();
      }
    })());
    return;
  }

  if (url.pathname.endsWith(".webmanifest") ||
      url.pathname.endsWith(".svg") ||
      url.pathname.endsWith(".png")) {
    event.respondWith((async () => {
      const cached = await caches.match(request);
      if (cached) return cached;
      try { return await fetch(request); }
      catch (_) { return Response.error(); }
    })());
  }
});
