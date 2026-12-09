import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Fallback poller for the Admin Dashboard so updates from background jobs (e.g. Solid Queue
// auto-checkout) or transient WebSocket drops still refresh whichever tab/filter is visible.
export default class extends Controller {
  static values = {
    url: String,
    version: String,
    interval: { type: Number, default: 15000 }
  }

  connect() {
    this.timer = setInterval(() => this.checkForUpdates(), this.intervalValue)
  }

  disconnect() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
  }

  async checkForUpdates() {
    if (document.hidden) return
    if (document.querySelector(".modal.show, .dropdown-menu.show")) return
    if (document.activeElement?.matches("input, textarea, select")) return

    try {
      const response = await fetch(this.urlValue, {
        headers: { Accept: "application/json" },
        credentials: "same-origin"
      })
      if (!response.ok) return

      const data = await response.json()
      if (data.version && data.version !== this.versionValue) {
        this.versionValue = data.version
        Turbo.visit(window.location.href, { action: "replace" })
      }
    } catch (_) {
      // Ignore transient network errors and retry on next interval
    }
  }
}
