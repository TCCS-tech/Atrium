import { Controller } from "@hotwired/stimulus"

// Handles phone-number sign-in inside #manualEntryModal via fetch so errors display inline
// without reloading the page, while showing a loading spinner on the Sign In button.
export default class extends Controller {
  static targets = ["form", "phone", "error", "submitBtn"]
  static values = {
    open: { type: Boolean, default: false }
  }

  connect() {
    this.submitting = false
    this.originalBtnHtml = this.hasSubmitBtnTarget ? this.submitBtnTarget.innerHTML : null

    this.boundShown = () => {
      if (this.hasPhoneTarget) this.phoneTarget.focus()
    }
    this.boundHidden = () => {
      this.clearError()
      this.resetButton()
    }
    this.element.addEventListener("shown.bs.modal", this.boundShown)
    this.element.addEventListener("hidden.bs.modal", this.boundHidden)

    if (this.openValue) {
      this.openModal()
    }
  }

  disconnect() {
    this.element.removeEventListener("shown.bs.modal", this.boundShown)
    this.element.removeEventListener("hidden.bs.modal", this.boundHidden)
  }

  async submit(event) {
    event.preventDefault()
    if (this.submitting || !this.hasFormTarget) return

    const phone = this.hasPhoneTarget ? this.phoneTarget.value.trim() : ""
    if (!phone) {
      this.showError("Please enter your mobile phone number.")
      return
    }

    this.submitting = true
    this.clearError()
    this.setLoading()

    try {
      const formData = new FormData(this.formTarget)
      const csrfToken = document.querySelector("meta[name='csrf-token']")?.content
      const headers = { Accept: "application/json" }
      if (csrfToken) headers["X-CSRF-Token"] = csrfToken

      const response = await fetch(this.formTarget.action, {
        method: "POST",
        headers,
        credentials: "same-origin",
        body: formData
      })

      const data = await response.json().catch(() => ({}))

      if (response.ok && data.redirect_url) {
        window.location.assign(data.redirect_url)
        return
      }

      this.showError(data.error || "Could not sign in with that phone number. Please try again.")
      this.resetButton()
      if (this.hasPhoneTarget) {
        this.phoneTarget.focus()
        this.phoneTarget.select()
      }
    } catch (_) {
      this.showError("Network error while signing in. Please try again.")
      this.resetButton()
    } finally {
      this.submitting = false
    }
  }

  setLoading() {
    if (!this.hasSubmitBtnTarget) return
    this.originalBtnHtml ||= this.submitBtnTarget.innerHTML
    this.submitBtnTarget.disabled = true
    this.submitBtnTarget.setAttribute("aria-busy", "true")
    this.submitBtnTarget.innerHTML =
      `<span class="spinner-border spinner-border-sm" role="status" aria-hidden="true"></span> ` +
      `<span>Signing In...</span>`
  }

  resetButton() {
    if (!this.hasSubmitBtnTarget) return
    this.submitBtnTarget.disabled = false
    this.submitBtnTarget.removeAttribute("aria-busy")
    if (this.originalBtnHtml) {
      this.submitBtnTarget.innerHTML = this.originalBtnHtml
    }
  }

  showError(message) {
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = message
    this.errorTarget.classList.remove("d-none")
  }

  clearError() {
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = ""
    this.errorTarget.classList.add("d-none")
  }

  openModal() {
    const show = () => {
      if (!window.bootstrap?.Modal) return false
      window.bootstrap.Modal.getOrCreateInstance(this.element).show()
      return true
    }
    if (!show()) {
      window.addEventListener("load", show, { once: true })
    }
  }
}
