// Minimal PWA service worker — intentionally does NOT cache HTML responses
// so CSRF tokens, live Action Cable streams, and camera pages stay fresh.
self.addEventListener("install", () => {
  self.skipWaiting()
})

self.addEventListener("activate", (event) => {
  event.waitUntil(self.clients.claim())
})
