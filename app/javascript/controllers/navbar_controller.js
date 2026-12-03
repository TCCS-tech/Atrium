import { Controller } from "@hotwired/stimulus"

// Reliable mobile navbar toggle that works cleanly across Turbo Drive navigations.
export default class extends Controller {
  static targets = ["menu", "button"]

  connect() {
    this.boundClose = () => this.close()
    document.addEventListener("turbo:before-cache", this.boundClose)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.boundClose)
  }

  toggle() {
    const isOpen = this.menuTarget.classList.toggle("show")
    if (this.hasButtonTarget) {
      this.buttonTarget.setAttribute("aria-expanded", String(isOpen))
    }
  }

  close() {
    this.menuTarget.classList.remove("show")
    if (this.hasButtonTarget) {
      this.buttonTarget.setAttribute("aria-expanded", "false")
    }
  }
}
