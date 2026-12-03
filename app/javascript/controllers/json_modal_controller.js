import { Controller } from "@hotwired/stimulus"

// Opens a Bootstrap modal displaying pretty-printed screening JSON for Admin review.
export default class extends Controller {
  static targets = ["modal", "title", "subtitle", "body", "copyBtn"]

  open(event) {
    const btn = event.currentTarget
    const title = btn.dataset.jsonTitle || "Screening Response JSON"
    const subtitle = btn.dataset.jsonSubtitle || ""
    const raw = btn.dataset.jsonPayload || "{}"

    let formatted = raw
    try {
      formatted = JSON.stringify(JSON.parse(raw), null, 2)
    } catch (_) {}

    this.lastFormatted = formatted
    if (this.hasTitleTarget) this.titleTarget.textContent = title
    if (this.hasSubtitleTarget) this.subtitleTarget.textContent = subtitle
    if (this.hasBodyTarget) this.bodyTarget.textContent = formatted
    if (this.hasCopyBtnTarget) this.copyBtnTarget.textContent = "Copy JSON"

    if (window.bootstrap?.Modal && this.hasModalTarget) {
      window.bootstrap.Modal.getOrCreateInstance(this.modalTarget).show()
    }
  }

  async copy() {
    if (!this.lastFormatted) return
    try {
      await navigator.clipboard.writeText(this.lastFormatted)
      if (this.hasCopyBtnTarget) {
        this.copyBtnTarget.textContent = "Copied!"
        setTimeout(() => {
          if (this.hasCopyBtnTarget) this.copyBtnTarget.textContent = "Copy JSON"
        }, 1800)
      }
    } catch (_) {}
  }
}
