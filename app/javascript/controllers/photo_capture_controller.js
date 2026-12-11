import { Controller } from "@hotwired/stimulus"

const SAMPLE_WIDTH = 64
const SAMPLE_HEIGHT = 40
const POLL_INTERVAL_MS = 200
const CAMERA_WARMUP_MS = 500
const STILLNESS_DIFF_THRESHOLD = 13.0
const SCENE_CHANGE_DIFF_THRESHOLD = 2.5
const IDLE_SCENE_CHANGE_THRESHOLD = 6.0
const MIN_CONTRAST_THRESHOLD = 4.0
const REQUIRED_STEADY_TICKS = 1
const RECHECK_INTERVAL_MS = 1000
const FOCUS_SETTLE_RATIO = 1.2
const EVAL_MAX_DIMENSION = 640
const EVAL_JPEG_QUALITY = 0.80
const GUIDE_CROP_PAD_RATIO = 0.30
const MAX_CONSECUTIVE_ERRORS = 3
const READY_FLASH_MS = 220

// Captures the front of a driver's license via tablet/phone camera and attaches it to the file input.
// When autoCaptureUrl is configured (backed by Gemini Decisions API), runs a lightweight client-side
// stability gate and asks the server whether the framed card is sharp and ready — then locks in the
// exact high-resolution frame that passed inspection.
export default class extends Controller {
  static targets = [
    "viewport", "video", "guide", "hint", "autoStatus",
    "canvas", "preview", "fileInput", "startBtn", "snapBtn", "retakeBtn"
  ]

  static values = {
    autoStart: { type: Boolean, default: true },
    autoCaptureUrl: { type: String, default: "" },
    autoCaptureEnabled: { type: Boolean, default: true }
  }

  connect() {
    this.stream = null
    this.starting = false
    this.captureSessionId = 0
    this.pollTimer = null
    this.commitTimer = null
    this.abortController = null
    this.evaluating = false
    this.committing = false
    this.previewObjectUrl = null
    this.defaultHintText = this.hasHintTarget ? this.hintTarget.textContent.trim() : "Fit entire front of license inside box"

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
    this.revokePreviewUrl()
  }

  async startCamera(eventOrOptions = {}) {
    if (this.starting || this.stream) return
    const automatic = eventOrOptions?.automatic === true
    this.starting = true
    this.captureSessionId += 1
    const sessionId = this.captureSessionId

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
      this.setGuideState("idle", this.defaultHintText)
      this.updateAutoStatus("")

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

      if (sessionId !== this.captureSessionId) {
        this.stopStream()
        return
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
      await this.applyContinuousFocus(this.stream)

      if (sessionId === this.captureSessionId && this.shouldAutoCapture()) {
        this.startAutoCapture(sessionId)
      }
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

  async capture() {
    if (!this.hasVideoTarget || !this.stream) return
    this.captureSessionId += 1
    this.stopAutoCapture()

    const blob = await this.renderCroppedBlob(1000, 0.82)
    if (!blob) return
    this.finalizeCapturedBlob(blob)
  }

  previewFile() {
    const file = this.fileInputTarget.files[0]
    if (!file) return
    this.setPreviewUrl(URL.createObjectURL(file))
    this.previewTarget.classList.remove("d-none")
    if (this.hasViewportTarget) this.viewportTarget.classList.add("d-none")
    this.stopStream()
  }

  stopStream() {
    this.captureSessionId += 1
    this.stopAutoCapture()

    if (this.stream) {
      this.stream.getTracks().forEach((t) => t.stop())
      this.stream = null
    }
    if (this.hasVideoTarget) {
      this.videoTarget.pause()
      this.videoTarget.srcObject = null
    }
  }

  // --- Hybrid auto-capture loop (local stability gate + Gemini Decisions API) ---

  shouldAutoCapture() {
    return this.autoCaptureEnabledValue && this.autoCaptureUrlValue.trim().length > 0
  }

  startAutoCapture(sessionId) {
    this.stopAutoCapture()
    this.cameraStartedAt = performance.now()
    this.prevSample = null
    this.prevSharpness = 0
    this.lastEvaluatedSample = null
    this.lastEvaluatedAt = 0
    this.lastHint = null
    this.evalCount = 0
    this.lastModelStatus = ""
    this.steadyTicks = 0
    this.consecutiveErrors = 0
    this.evaluating = false
    this.committing = false

    this.pollTimer = setInterval(() => {
      this.autoCaptureTick(sessionId)
    }, POLL_INTERVAL_MS)
  }

  stopAutoCapture() {
    if (this.pollTimer) {
      clearInterval(this.pollTimer)
      this.pollTimer = null
    }
    if (this.commitTimer) {
      clearTimeout(this.commitTimer)
      this.commitTimer = null
    }
    if (this.abortController) {
      this.abortController.abort()
      this.abortController = null
    }
    this.evaluating = false
    this.committing = false
  }

  autoCaptureTick(sessionId) {
    if (sessionId !== this.captureSessionId || !this.stream || this.evaluating || this.committing) return

    const video = this.videoTarget
    if (!video.videoWidth || !video.videoHeight || video.readyState < 2) return

    const now = performance.now()
    if (now - this.cameraStartedAt < CAMERA_WARMUP_MS) return

    const sample = this.sampleGuideGrayscale(video)
    if (!sample) return

    const sharpness = this.sampleSharpness(sample)
    let motion = 0
    if (this.prevSample) {
      motion = this.meanAbsDiff(sample, this.prevSample)
      this.steadyTicks = motion < STILLNESS_DIFF_THRESHOLD ? this.steadyTicks + 1 : 0
    } else {
      this.steadyTicks = 0
    }

    const focusStillHunting = this.prevSharpness > 0 && sharpness > this.prevSharpness * FOCUS_SETTLE_RATIO
    this.prevSample = sample
    this.prevSharpness = sharpness

    if (this.steadyTicks < REQUIRED_STEADY_TICKS) {
      this.updateLocalGateStatus(`waiting to steady (motion=${motion.toFixed(1)}/${STILLNESS_DIFF_THRESHOLD})`)
      return
    }
    if (focusStillHunting) {
      this.updateLocalGateStatus(`focusing (sharp=${sharpness.toFixed(1)})`)
      return
    }
    if (this.sampleContrast(sample) < MIN_CONTRAST_THRESHOLD) return

    const sceneDiff = this.lastEvaluatedSample
      ? this.meanAbsDiff(sample, this.lastEvaluatedSample)
      : Infinity

    if (this.lastHint === "show_id") {
      if (sceneDiff < IDLE_SCENE_CHANGE_THRESHOLD) {
        this.updateLocalGateStatus(`idle — waiting for ID (diff=${sceneDiff.toFixed(1)}/${IDLE_SCENE_CHANGE_THRESHOLD})`)
        return
      }
    } else {
      const sceneChanged = sceneDiff >= SCENE_CHANGE_DIFF_THRESHOLD
      const recheckDue = (now - this.lastEvaluatedAt) >= RECHECK_INTERVAL_MS
      if (!sceneChanged && !recheckDue) return
    }

    this.evaluateCurrentFrame(sample, sessionId, motion, sharpness)
  }

  async evaluateCurrentFrame(sample, sessionId, motion = 0, sharpness = 0) {
    this.evaluating = true
    this.lastEvaluatedSample = sample
    this.lastEvaluatedAt = performance.now()

    try {
      // Capture both the full-resolution candidate and evaluation frame from the exact
      // same instant so network latency never causes a blurry late capture.
      const [candidateBlob, thumbBlob] = await Promise.all([
        this.renderCroppedBlob(1000, 0.85),
        this.renderCroppedBlob(EVAL_MAX_DIMENSION, EVAL_JPEG_QUALITY)
      ])

      if (sessionId !== this.captureSessionId || !candidateBlob || !thumbBlob) return

      this.setGuideState("checking")
      this.updateLocalGateStatus(`checking... (motion=${motion.toFixed(1)}, sharp=${sharpness.toFixed(1)})`)

      const formData = new FormData()
      formData.append("frame", thumbBlob, "frame.jpg")

      const controller = new AbortController()
      this.abortController = controller

      const headers = { Accept: "application/json" }
      const csrfToken = document.querySelector("meta[name='csrf-token']")?.content
      if (csrfToken) headers["X-CSRF-Token"] = csrfToken

      const response = await fetch(this.autoCaptureUrlValue, {
        method: "POST",
        headers,
        body: formData,
        credentials: "same-origin",
        signal: controller.signal
      })

      if (sessionId !== this.captureSessionId) return

      if (!response.ok) {
        throw new Error(`HTTP ${response.status}`)
      }

      const data = await response.json()
      if (sessionId !== this.captureSessionId) return

      if (data.disabled) {
        this.stopAutoCapture()
        this.setGuideState("idle", this.defaultHintText)
        this.updateAutoStatus("Auto-capture unavailable (manual mode)")
        return
      }

      if (data.error) {
        throw new Error(data.error)
      }

      this.consecutiveErrors = 0
      this.evalCount += 1
      this.lastHint = data.hint || null
      this.lastModelStatus = this.formatAutoStatus(data)
      this.updateAutoStatus(this.lastModelStatus)

      if (data.ready) {
        this.stopAutoCapture()
        this.committing = true
        this.setGuideState("ready", "ID captured!")
        this.commitTimer = setTimeout(() => {
          if (sessionId !== this.captureSessionId) return
          this.finalizeCapturedBlob(candidateBlob)
        }, READY_FLASH_MS)
      } else {
        const state = data.hint && data.hint !== "show_id" ? "coaching" : "idle"
        this.setGuideState(state, data.message || this.defaultHintText)
      }
    } catch (err) {
      if (err?.name === "AbortError" || sessionId !== this.captureSessionId) return

      console.warn("[PhotoCapture] Auto-capture check failed:", err)
      this.consecutiveErrors += 1
      this.updateAutoStatus(`Check error (${this.consecutiveErrors}/${MAX_CONSECUTIVE_ERRORS}): ${err.message}`)

      if (this.consecutiveErrors >= MAX_CONSECUTIVE_ERRORS) {
        this.stopAutoCapture()
        this.setGuideState("idle", "Tap Take Photo when ready")
      } else {
        this.setGuideState("idle")
      }
    } finally {
      this.abortController = null
      this.evaluating = false
    }
  }

  // --- Frame rendering, grayscale sampling & UI helpers ---

  renderCroppedBlob(maxDimension, quality) {
    const video = this.videoTarget
    const vw = video.videoWidth || 800
    const vh = video.videoHeight || 600
    const crop = this.guideCropRect(video, vw, vh)

    const downscale = Math.min(1, maxDimension / Math.max(crop.sw, crop.sh))
    const outW = Math.max(1, Math.round(crop.sw * downscale))
    const outH = Math.max(1, Math.round(crop.sh * downscale))

    const canvas = maxDimension >= 1000 ? this.canvasTarget : this.getThumbCanvas()
    canvas.width = outW
    canvas.height = outH
    const ctx = canvas.getContext("2d")
    ctx.drawImage(video, crop.sx, crop.sy, crop.sw, crop.sh, 0, 0, outW, outH)

    return new Promise((resolve) => {
      canvas.toBlob((blob) => resolve(blob), "image/jpeg", quality)
    })
  }

  finalizeCapturedBlob(blob) {
    const file = new File([blob], "license_front.jpg", { type: "image/jpeg" })
    const dt = new DataTransfer()
    dt.items.add(file)
    this.fileInputTarget.files = dt.files

    this.setPreviewUrl(URL.createObjectURL(blob))
    this.previewTarget.classList.remove("d-none")
    if (this.hasViewportTarget) this.viewportTarget.classList.add("d-none")
    this.snapBtnTarget.classList.add("d-none")
    this.retakeBtnTarget.classList.remove("d-none")
    this.stopStream()
  }

  sampleGuideGrayscale(video) {
    const vw = video.videoWidth
    const vh = video.videoHeight
    if (!vw || !vh) return null

    const crop = this.guideCropRect(video, vw, vh)
    const canvas = this.getSampleCanvas()
    const ctx = canvas.getContext("2d", { willReadFrequently: true })
    ctx.drawImage(video, crop.sx, crop.sy, crop.sw, crop.sh, 0, 0, SAMPLE_WIDTH, SAMPLE_HEIGHT)

    const rgba = ctx.getImageData(0, 0, SAMPLE_WIDTH, SAMPLE_HEIGHT).data
    const gray = new Uint8Array(SAMPLE_WIDTH * SAMPLE_HEIGHT)
    for (let i = 0, p = 0; i < gray.length; i++, p += 4) {
      gray[i] = (rgba[p] * 77 + rgba[p + 1] * 150 + rgba[p + 2] * 29) >> 8
    }
    return gray
  }

  meanAbsDiff(a, b) {
    let sum = 0
    for (let i = 0; i < a.length; i++) {
      sum += Math.abs(a[i] - b[i])
    }
    return sum / a.length
  }

  sampleContrast(gray) {
    let sum = 0
    for (let i = 0; i < gray.length; i++) sum += gray[i]
    const mean = sum / gray.length

    let dev = 0
    for (let i = 0; i < gray.length; i++) dev += Math.abs(gray[i] - mean)
    return dev / gray.length
  }

  // Lightweight Sobel/gradient edge energy on the 64x40 grayscale sample to detect focus settling.
  sampleSharpness(gray) {
    let sum = 0
    let count = 0
    for (let y = 1; y < SAMPLE_HEIGHT - 1; y++) {
      const row = y * SAMPLE_WIDTH
      for (let x = 1; x < SAMPLE_WIDTH - 1; x++) {
        const i = row + x
        const gx = Math.abs(gray[i + 1] - gray[i - 1])
        const gy = Math.abs(gray[i + SAMPLE_WIDTH] - gray[i - SAMPLE_WIDTH])
        sum += gx + gy
        count += 1
      }
    }
    return count > 0 ? sum / count : 0
  }

  async applyContinuousFocus(stream) {
    try {
      const track = stream?.getVideoTracks?.()[0]
      if (!track || typeof track.getCapabilities !== "function") return
      const caps = track.getCapabilities()
      if (Array.isArray(caps.focusMode) && caps.focusMode.includes("continuous")) {
        await track.applyConstraints({ advanced: [{ focusMode: "continuous" }] })
      }
    } catch (_) {
      // Optional camera hint — safely ignored where unsupported.
    }
  }

  updateLocalGateStatus(gateText) {
    const combined = this.lastModelStatus ? `${this.lastModelStatus} | ${gateText}` : gateText
    this.updateAutoStatus(combined)
  }

  getSampleCanvas() {
    if (!this.sampleCanvas) {
      this.sampleCanvas = document.createElement("canvas")
      this.sampleCanvas.width = SAMPLE_WIDTH
      this.sampleCanvas.height = SAMPLE_HEIGHT
    }
    return this.sampleCanvas
  }

  getThumbCanvas() {
    if (!this.thumbCanvas) {
      this.thumbCanvas = document.createElement("canvas")
    }
    return this.thumbCanvas
  }

  setGuideState(state, hintText = null) {
    const guide = this.hasGuideTarget ? this.guideTarget : null
    if (guide) {
      if (state === "checking") {
        guide.classList.add("is-checking")
      } else {
        guide.classList.remove("is-checking")
        guide.classList.toggle("is-coaching", state === "coaching")
        guide.classList.toggle("is-ready", state === "ready")
      }
    }

    if (this.hasHintTarget) {
      if (hintText !== null) {
        this.hintTarget.textContent = hintText
      }
      if (state !== "checking") {
        this.hintTarget.classList.toggle("is-coaching", state === "coaching")
        this.hintTarget.classList.toggle("is-ready", state === "ready")
      }
    }
  }

  updateAutoStatus(text) {
    if (!this.hasAutoStatusTarget) return
    this.autoStatusTarget.textContent = text
    this.autoStatusTarget.classList.toggle("d-none", !text)
  }

  formatAutoStatus(data) {
    const s = data.scores || {}
    const parts = [`#${this.evalCount}`]
    if (typeof s.is_front_of_id === "number") parts.push(`front=${Math.round(s.is_front_of_id * 100)}%`)
    if (typeof s.fully_in_frame === "number") parts.push(`frame=${Math.round(s.fully_in_frame * 100)}%`)
    if (typeof s.portrait_clear === "number") parts.push(`clear=${Math.round(s.portrait_clear * 100)}%`)
    if (data.hint) parts.push(`hint=${data.hint}`)
    if (typeof data.duration_ms === "number") parts.push(`${data.duration_ms}ms`)
    return parts.join(" · ")
  }

  setPreviewUrl(url) {
    this.revokePreviewUrl()
    this.previewObjectUrl = url
    this.previewTarget.src = url
  }

  revokePreviewUrl() {
    if (this.previewObjectUrl) {
      URL.revokeObjectURL(this.previewObjectUrl)
      this.previewObjectUrl = null
    }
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

    const padX = guideRect.width * GUIDE_CROP_PAD_RATIO
    const padY = guideRect.height * GUIDE_CROP_PAD_RATIO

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
}
