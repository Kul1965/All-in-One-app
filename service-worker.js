const CACHE_NAME = "all-in-one-shell-v153";;;;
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
  "./restaurant-home-order.html",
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


// Customer restaurant order web-push notifications.
self.addEventListener("push", event => {
  let payload = {};
  try { payload = event.data ? event.data.json() : {}; }
  catch (_) { payload = { title: "Restaurant order update", body: event.data ? event.data.text() : "Your order status has changed." }; }
  const title = payload.title || "Restaurant order update";
  const options = {
    body: payload.body || "Your restaurant order has been updated.",
    tag: payload.tag || "restaurant-order-update",
    icon: "./icons/app-icon.png",
    badge: "./icons/app-icon.png",
    data: { url: payload.url || "./restaurant-order.html" },
    renotify: true
  };
  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener("notificationclick", event => {
  event.notification.close();
  const target = new URL(event.notification.data?.url || "./restaurant-order.html", self.registration.scope).href;
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    for (const client of windows) {
      if ("focus" in client) {
        try { await client.navigate(target); } catch (_) {}
        return client.focus();
      }
    }
    if (self.clients.openWindow) return self.clients.openWindow(target);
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
