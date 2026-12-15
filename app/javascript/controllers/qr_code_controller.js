import { Controller } from "@hotwired/stimulus"

// Generates a scannable QR code PNG data URL in the browser (no build step).
export default class extends Controller {
  static targets = ["image", "download"]
  static values = {
    url: String,
    filename: { type: String, default: "atrium-qr.png" },
    logo: { type: String, default: "" }
  }

  async connect() {
    if (!this.hasUrlValue || !this.urlValue) return

    try {
      const mod = await import("https://cdn.jsdelivr.net/npm/qrcode@1.5.4/+esm")
      const QRCode = mod.default || mod

      const canvas = document.createElement("canvas")
      await QRCode.toCanvas(canvas, this.urlValue, {
        width: 512,
        margin: 2,
        errorCorrectionLevel: "H",
        color: {
          dark: "#0c2340",
          light: "#ffffff"
        }
      })

      if (this.hasLogoValue && this.logoValue) {
        await this.drawCenterLogo(canvas, this.logoValue)
      }

      const dataUrl = canvas.toDataURL("image/png")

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

  async drawCenterLogo(canvas, logoUrl) {
    try {
      const logoImg = await this.loadImage(logoUrl)
      const ctx = canvas.getContext("2d")
      const size = canvas.width

      // Keep the center badge ~24% of width (~6% of total area), well within
      // QR error correction level H (30% recovery) for reliable scanning.
      const badgeSize = Math.round(size * 0.24)
      const badgeX = Math.round((size - badgeSize) / 2)
      const badgeY = Math.round((size - badgeSize) / 2)
      const badgeRadius = Math.round(badgeSize * 0.22)

      ctx.save()
      this.traceRoundedRect(ctx, badgeX, badgeY, badgeSize, badgeSize, badgeRadius)
      ctx.fillStyle = "#ffffff"
      ctx.fill()
      ctx.restore()

      const padding = Math.round(badgeSize * 0.12)
      const logoSize = badgeSize - padding * 2
      const logoX = badgeX + padding
      const logoY = badgeY + padding

      ctx.save()
      ctx.imageSmoothingEnabled = true
      ctx.imageSmoothingQuality = "high"
      ctx.drawImage(logoImg, logoX, logoY, logoSize, logoSize)
      ctx.restore()
    } catch (err) {
      console.warn("[QrCode] Failed to draw center logo, using plain QR code", err)
    }
  }

  loadImage(src) {
    return new Promise((resolve, reject) => {
      const img = new Image()
      img.crossOrigin = "anonymous"
      img.onload = () => resolve(img)
      img.onerror = reject
      img.src = src
    })
  }

  traceRoundedRect(ctx, x, y, width, height, radius) {
    const r = Math.min(radius, width / 2, height / 2)
    ctx.beginPath()
    ctx.moveTo(x + r, y)
    ctx.arcTo(x + width, y, x + width, y + height, r)
    ctx.arcTo(x + width, y + height, x, y + height, r)
    ctx.arcTo(x, y + height, x, y, r)
    ctx.arcTo(x, y, x + width, y, r)
    ctx.closePath()
  }
}
