import { Controller } from "@hotwired/stimulus"

// Resilient fallback alongside Turbo Streams Action Cable:
// While a visit is in pending_review, polls the visit's JSON status every 3s so that
// even if an iPad/iPhone WebSocket drops over Wi-Fi or a proxy, the screen still
// updates automatically when an Admin clicks Override or Deny.
export default class extends Controller {
  static values = {
    url: String,
    interval: { type: Number, default: 3000 }
  }

  connect() {
    if (!this.hasUrlValue || !this.urlValue) return
    this.timer = setInterval(() => this.checkStatus(), this.intervalValue)
  }

  disconnect() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
  }

  async checkStatus() {
    try {
      const response = await fetch(this.urlValue, {
        headers: { "Accept": "application/json" },
        credentials: "same-origin",
        cache: "no-store"
      })
      if (!response.ok) return
      const data = await response.json()
      if (data.status && data.status !== "pending_review") {
        this.disconnect()
        window.location.reload()
      }
    } catch (_) {}
  }
}
