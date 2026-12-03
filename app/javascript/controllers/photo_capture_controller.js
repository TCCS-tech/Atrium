import { Controller } from "@hotwired/stimulus"

// Captures the front of a driver's license via tablet/phone camera and attaches it to the file input.
export default class extends Controller {
  static targets = ["viewport", "video", "canvas", "preview", "fileInput", "startBtn", "snapBtn", "retakeBtn"]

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
    canvas.width = video.videoWidth || 800
    canvas.height = video.videoHeight || 600
    const ctx = canvas.getContext("2d")
    ctx.drawImage(video, 0, 0, canvas.width, canvas.height)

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
    }, "image/jpeg", 0.9)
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
