import { Controller } from "@hotwired/stimulus"

// Displays the branded kiosk sign-out confirmation modal and fades it out automatically.
export default class extends Controller {
  static values = {
    duration: { type: Number, default: 5000 }
  }

  connect() {
    this.closing = false
    this.boundKeydown = (event) => {
      if (event.key === "Escape") this.close()
    }
    document.addEventListener("keydown", this.boundKeydown)

    this.timer = setTimeout(() => this.close(), this.durationValue)
  }

  disconnect() {
    this.clearTimers()
    document.removeEventListener("keydown", this.boundKeydown)
  }

  backdropClick(event) {
    if (event.target === this.element) {
      this.close()
    }
  }

  close() {
    if (this.closing) return
    this.closing = true
    this.clearTimers()

    this.element.classList.add("is-fading")
    this.removeTimer = setTimeout(() => {
      this.element.remove()
    }, 400)
  }

  clearTimers() {
    if (this.timer) {
      clearTimeout(this.timer)
      this.timer = null
    }
    if (this.removeTimer) {
      clearTimeout(this.removeTimer)
      this.removeTimer = null
    }
  }
}
