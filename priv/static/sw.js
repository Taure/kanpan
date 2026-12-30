"use strict";
// Push only: nothing is cached, so no token or card outlives the page.
// A push carries a count and no agent text, so a lock screen shows only that.

self.addEventListener("push", (e) => {
  let open = 0;
  try { open = Number(e.data.json().open) || 0; } catch (_) { open = 0; }
  const body = open === 1 ? "1 card waits" : open > 1 ? open + " cards wait" : "A card waits";
  e.waitUntil(self.registration.showNotification("kanpan", {
    body, tag: "kanpan", renotify: true, icon: "/assets/icon-192.png"
  }));
});

self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((ws) => {
    for (const w of ws) if ("focus" in w) return w.focus();
    return self.clients.openWindow("/");
  }));
});
