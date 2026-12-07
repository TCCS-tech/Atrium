import { Controller } from "@hotwired/stimulus"

// Auto-dismisses non-error flash toasts after a short delay (pauses on hover).
export default class extends Controller {
  static values = {
    autoDismiss: { type: Boolean, default: true },
    delay: { type: Number, default: 4000 }
  }

  connect() {
    if (this.autoDismissValue) {
      this.scheduleDismiss()
    }
  }

  disconnect() {
    this.clearTimer()
  }

  pause() {
    this.clearTimer()
  }

  resume() {
    if (this.autoDismissValue) {
      this.scheduleDismiss()
    }
  }

  scheduleDismiss() {
    this.clearTimer()
    this.timer = setTimeout(() => this.dismiss(), this.delayValue)
  }

  dismiss() {
    this.clearTimer()
    if (window.bootstrap?.Alert) {
      window.bootstrap.Alert.getOrCreateInstance(this.element).close()
    } else {
      this.element.remove()
    }
  }

  clearTimer() {
    if (this.timer) {
      clearTimeout(this.timer)
      this.timer = null
    }
  }
}
