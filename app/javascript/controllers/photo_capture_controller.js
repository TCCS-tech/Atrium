import { Controller } from "@hotwired/stimulus"

// Captures the front of a driver's license via tablet/phone camera and attaches it to the file input.
export default class extends Controller {
  static targets = ["viewport", "video", "guide", "canvas", "preview", "fileInput", "startBtn", "snapBtn", "retakeBtn"]

  static values = {
    autoStart: { type: Boolean, default: true }
  }

  connect() {
    this.stream = null
    this.starting = false

    this.boundStop = () => this.stopStream()
    document.addEventListener("turbo:before-cache", this.boundStop)
    window.addEventListener("pagehide", this.boundStop)

    if (this.autoStartValue) {
      requestAnimationFrame(() => this.startCamera({ automatic: true }))
    }
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.boundStop)
    window.removeEventListener("pagehide", this.boundStop)
    this.stopStream()
  }

  async startCamera(eventOrOptions = {}) {
    if (this.starting || this.stream) return
    const automatic = eventOrOptions?.automatic === true
    this.starting = true

    try {
      const video = this.videoTarget
      video.muted = true
      video.playsInline = true
      video.autoplay = true
      video.setAttribute("playsinline", "")
      video.setAttribute("webkit-playsinline", "")
      video.setAttribute("muted", "")
      video.setAttribute("autoplay", "")

      if (this.hasViewportTarget) this.viewportTarget.classList.remove("d-none")
      this.previewTarget.classList.add("d-none")
      this.startBtnTarget.classList.add("d-none")
      this.snapBtnTarget.classList.remove("d-none")
      this.retakeBtnTarget.classList.add("d-none")

      try {
        this.stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: { ideal: "environment" }, width: { ideal: 1920 }, height: { ideal: 1080 } },
          audio: false
        })
      } catch (_) {
        this.stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: "environment" },
          audio: false
        })
      }

      video.srcObject = this.stream
      await new Promise((resolve) => {
        if (video.readyState >= 2) {
          resolve()
        } else {
          video.onloadedmetadata = () => resolve()
        }
      })
      await video.play()
    } catch (err) {
      console.error("[PhotoCapture]", err)
      this.stopStream()
      this.startBtnTarget.classList.remove("d-none")
      this.snapBtnTarget.classList.add("d-none")
      if (!automatic) {
        this.fileInputTarget.click()
      }
    } finally {
      this.starting = false
    }
  }

  capture() {
    const video = this.videoTarget
    const canvas = this.canvasTarget
    const vw = video.videoWidth || 800
    const vh = video.videoHeight || 600
    const crop = this.guideCropRect(video, vw, vh)

    const maxDimension = 1000
    const downscale = Math.min(1, maxDimension / Math.max(crop.sw, crop.sh))
    const outW = Math.max(1, Math.round(crop.sw * downscale))
    const outH = Math.max(1, Math.round(crop.sh * downscale))

    canvas.width = outW
    canvas.height = outH
    const ctx = canvas.getContext("2d")
    ctx.drawImage(video, crop.sx, crop.sy, crop.sw, crop.sh, 0, 0, outW, outH)

    canvas.toBlob((blob) => {
      if (!blob) return
      const file = new File([blob], "license_front.jpg", { type: "image/jpeg" })
      const dt = new DataTransfer()
      dt.items.add(file)
      this.fileInputTarget.files = dt.files

      this.previewTarget.src = URL.createObjectURL(blob)
      this.previewTarget.classList.remove("d-none")
      if (this.hasViewportTarget) this.viewportTarget.classList.add("d-none")
      this.snapBtnTarget.classList.add("d-none")
      this.retakeBtnTarget.classList.remove("d-none")
      this.stopStream()
    }, "image/jpeg", 0.82)
  }

  // Maps the on-screen dotted guide rectangle back into native video pixel coordinates,
  // accounting for the video element's CSS object-fit: cover scaling and centering.
  guideCropRect(video, vw, vh) {
    const guide = this.hasGuideTarget
      ? this.guideTarget
      : (this.hasViewportTarget ? this.viewportTarget.querySelector(".kiosk-scanner-guide") : null)

    if (!guide) {
      return { sx: 0, sy: 0, sw: vw, sh: vh }
    }

    const videoRect = video.getBoundingClientRect()
    const guideRect = guide.getBoundingClientRect()
    if (videoRect.width <= 0 || videoRect.height <= 0 || guideRect.width <= 0 || guideRect.height <= 0) {
      return { sx: 0, sy: 0, sw: vw, sh: vh }
    }

    const scale = Math.max(videoRect.width / vw, videoRect.height / vh)
    const offsetX = (vw * scale - videoRect.width) / 2
    const offsetY = (vh * scale - videoRect.height) / 2

    const padX = guideRect.width * 0.18
    const padY = guideRect.height * 0.18

    const rawSx = (guideRect.left - padX - videoRect.left + offsetX) / scale
    const rawSy = (guideRect.top - padY - videoRect.top + offsetY) / scale
    const rawSw = (guideRect.width + padX * 2) / scale
    const rawSh = (guideRect.height + padY * 2) / scale

    const sx = Math.max(0, Math.min(vw - 1, Math.round(rawSx)))
    const sy = Math.max(0, Math.min(vh - 1, Math.round(rawSy)))
    const sw = Math.max(1, Math.min(vw - sx, Math.round(rawSw)))
    const sh = Math.max(1, Math.min(vh - sy, Math.round(rawSh)))

    return { sx, sy, sw, sh }
  }

  previewFile() {
    const file = this.fileInputTarget.files[0]
    if (!file) return
    this.previewTarget.src = URL.createObjectURL(file)
    this.previewTarget.classList.remove("d-none")
    if (this.hasViewportTarget) this.viewportTarget.classList.add("d-none")
    this.stopStream()
  }

  stopStream() {
    if (this.stream) {
      this.stream.getTracks().forEach((t) => t.stop())
      this.stream = null
    }
    if (this.hasVideoTarget) {
      this.videoTarget.pause()
      this.videoTarget.srcObject = null
    }
  }
}
