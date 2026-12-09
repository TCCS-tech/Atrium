import { Controller } from "@hotwired/stimulus"

// Disables the submit button and shows a spinner while a form submission is in flight.
export default class extends Controller {
  static targets = ["button"]
  static values = {
    label: { type: String, default: "Submitting..." }
  }

  connect() {
    this.originalHtml = this.hasButtonTarget ? this.buttonTarget.innerHTML : null
    this.boundReset = () => this.reset()
    this.element.addEventListener("turbo:submit-end", this.boundReset)
    window.addEventListener("pageshow", this.boundReset)
  }

  disconnect() {
    this.element.removeEventListener("turbo:submit-end", this.boundReset)
    window.removeEventListener("pageshow", this.boundReset)
  }

  start() {
    if (!this.hasButtonTarget || this.buttonTarget.disabled) return

    this.originalHtml ||= this.buttonTarget.innerHTML
    this.buttonTarget.disabled = true
    this.buttonTarget.setAttribute("aria-busy", "true")
    this.buttonTarget.innerHTML =
      `<span class="spinner-border spinner-border-sm" role="status" aria-hidden="true"></span> ` +
      `<span>${this.labelValue}</span>`
  }

  reset() {
    if (!this.hasButtonTarget) return

    this.buttonTarget.disabled = false
    this.buttonTarget.removeAttribute("aria-busy")
    if (this.originalHtml) {
      this.buttonTarget.innerHTML = this.originalHtml
    }
  }
}
