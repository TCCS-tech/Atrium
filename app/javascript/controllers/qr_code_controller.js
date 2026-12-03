import { Controller } from "@hotwired/stimulus"

// Generates a scannable QR code PNG data URL in the browser (no build step).
export default class extends Controller {
  static targets = ["image", "download"]
  static values = {
    url: String,
    filename: { type: String, default: "atrium-qr.png" }
  }

  async connect() {
    if (!this.hasUrlValue || !this.urlValue) return

    try {
      const mod = await import("https://cdn.jsdelivr.net/npm/qrcode@1.5.4/+esm")
      const QRCode = mod.default || mod
      const dataUrl = await QRCode.toDataURL(this.urlValue, {
        width: 240,
        margin: 2,
        color: {
          dark: "#0c2340",
          light: "#ffffff"
        }
      })

      if (this.hasImageTarget) {
        this.imageTarget.src = dataUrl
        this.imageTarget.classList.remove("d-none")
      }

      if (this.hasDownloadTarget) {
        this.downloadTarget.href = dataUrl
        this.downloadTarget.download = this.filenameValue
        this.downloadTarget.classList.remove("d-none")
      }
    } catch (err) {
      console.error("[QrCode]", err)
    }
  }
}
