import { Controller } from "@hotwired/stimulus"
import { analyzeFrame, evaluationDue, FRAME_HEIGHT, FRAME_WIDTH, guideCropRect, meanAbsDiff } from "license_frame"

const POLL_INTERVAL_MS = 200
const CAMERA_WARMUP_MS = 500
const STILLNESS_DIFF_THRESHOLD = 13
const MIN_SHARPNESS = 45
const MIN_BRIGHTNESS = 40
const CANDIDATE_COUNT = 3
const MAX_CAPTURE_DIMENSION = 1600
const EVAL_MAX_DIMENSION = 640
const GUIDE_CROP_PAD_RATIO = 0.12
const MAX_CONSECUTIVE_ERRORS = 3
const MAX_EVALS_PER_SESSION = 15
const REQUEST_TIMEOUT_MS = 5000
const SCAN_TIMEOUT_MS = 30000
const CAMERA_IDLE_TIMEOUT_MS = 60000
const READY_FLASH_MS = 220

function jpeg(canvas, quality) {
  return new Promise((resolve, reject) => {
    canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error("Image encoding failed")), "image/jpeg", quality)
  })
}

export default class extends Controller {
  static targets = [
    "viewport", "video", "guide", "hint", "autoStatus", "skipBtn", "frontHeading", "phone", "phoneError",
    "canvas", "livePreview", "preview", "fileInput", "startBtn", "snapBtn", "retakeBtn",
    "flipPrompt", "flipHeading"
  ]

  static values = {
    autoStart: { type: Boolean, default: true },
    autoCaptureUrl: { type: String, default: "" },
    autoCaptureEnabled: { type: Boolean, default: true }
  }

  initialize() {
    this.captureSessionId = 0
    this.candidates = []
    this.boundStop = () => this.stopStream()
    this.boundVisibility = () => {
      if (document.hidden && this.pollTimer) this.useManualMode()
    }
    this.boundSubmit = event => this.guardSubmission(event)
  }

  connect() {
    this.defaultHintText = this.hintTarget.textContent.trim()
    this.form = this.fileInputTarget.form
    this.form.addEventListener("submit", this.boundSubmit, true)
    document.addEventListener("turbo:before-cache", this.boundStop)
    document.addEventListener("visibilitychange", this.boundVisibility)
    window.addEventListener("pagehide", this.boundStop)

    if (this.hasFlipPromptTarget && !this.flipPromptTarget.hidden) {
      // The barcode stream can stay attached while the visitor turns the card.
      // Wait for confirmation before starting the preview or evaluating frames,
      // and release the camera if left idle on the prompt.
      this.flipHeadingTarget.focus()
      this.flipIdleTimer = setTimeout(() => this.releaseCamera(), CAMERA_IDLE_TIMEOUT_MS)
    } else if (this.hasPhoneTarget) {
      // A validation error returns to the profile, without reopening the camera.
      this.skipping = !this.fileInputTarget.files.length
      this.phoneTarget.focus()
    } else if (this.autoStartValue) {
      this.startFrame = requestAnimationFrame(() => this.startCamera({ automatic: true }))
    }
  }

  disconnect() {
    this.form.removeEventListener("submit", this.boundSubmit, true)
    document.removeEventListener("turbo:before-cache", this.boundStop)
    document.removeEventListener("visibilitychange", this.boundVisibility)
    window.removeEventListener("pagehide", this.boundStop)
    this.stopStream()
    this.revokePreviewUrl()
  }

  confirmFlip() {
    if (this.flipPromptTarget.hidden) return
    clearTimeout(this.flipIdleTimer)
    this.flipIdleTimer = null
    this.flipPromptTarget.hidden = true
    return this.startCamera({ automatic: true })
  }

  showProfile() {
    if (this.hasFlipPromptTarget) this.flipPromptTarget.hidden = true
    this.element.classList.remove("is-scanning-front")
    this.skipBtnTarget.classList.add("d-none")
    this.phoneTarget.focus()
  }

  registrationFinished(event) {
    if (event.detail.fetchResponse?.statusCode !== 422) return
    this.phoneTarget.setAttribute("aria-invalid", "true")
    this.phoneTarget.focus()
  }

  clearPhoneError() {
    this.phoneTarget.removeAttribute("aria-invalid")
    this.phoneErrorTarget.textContent = ""
  }

  skipPhoto() {
    if (this.committing) return
    if (this.hasFrontHeadingTarget) {
      this.stopStream()
      this.skipping = true
      this.startBtnTarget.classList.remove("d-none")
      this.snapBtnTarget.classList.add("d-none")
      this.showProfile()
      return
    }
    this.skipping = true
    try {
      this.form.requestSubmit()
    } finally {
      this.skipping = false
    }
  }

  // Intercept before submit-loading and Turbo serialize the form. Registration
  // without a photo remains possible through an explicit second submit button.
  guardSubmission(event) {
    if (this.fileInputTarget.files.length) return
    if (!this.committing && this.skipping) {
      this.stopStream()
      return
    }
    event.preventDefault()
    event.stopImmediatePropagation()
    if (this.committing) return
    if (this.hasSkipBtnTarget) this.skipBtnTarget.classList.remove("d-none")
    if (this.stream) {
      this.setGuideState("coaching", "Take a photo or continue without one")
      this.snapBtnTarget.focus()
    } else {
      this.startBtnTarget.focus()
    }
  }

  async startCamera(eventOrOptions = {}) {
    if (this.starting || this.stream) return
    this.starting = true
    this.skipping = false
    if (this.hasFrontHeadingTarget) {
      this.element.classList.add("is-scanning-front")
      this.skipBtnTarget.classList.remove("d-none")
      this.frontHeadingTarget.focus()
    }
    const sessionId = ++this.captureSessionId
    this.fileInputTarget.value = ""
    this.revokePreviewUrl()
    this.previewTarget.removeAttribute("src")
    this.previewTarget.classList.add("d-none")
    this.viewportTarget.classList.remove("d-none")
    this.startBtnTarget.classList.add("d-none")
    this.retakeBtnTarget.classList.add("d-none")
    this.snapBtnTarget.classList.remove("d-none")
    this.snapBtnTarget.disabled = true
    this.setGuideState("idle", this.defaultHintText)
    this.updateAutoStatus("")

    try {
      const video = this.videoTarget
      video.muted = true
      video.playsInline = true
      const handedOff = video.srcObject
      if (handedOff?.active) {
        this.stream = handedOff
        try {
          await this.playCamera(video)
        } catch {
          if (sessionId !== this.captureSessionId) return
          this.releaseCamera()
        }
      }

      if (sessionId !== this.captureSessionId) return
      if (!this.stream) {
        const stream = await this.openCamera(sessionId)
        if (sessionId !== this.captureSessionId) {
          stream.getTracks().forEach(track => track.stop())
          return
        }
        this.stream = stream
        video.srcObject = stream
        await this.playCamera(video)
        if (sessionId !== this.captureSessionId) return
        this.applyContinuousFocus(stream)
      }

      if (this.hasLivePreviewTarget) this.startLivePreview()
      this.snapBtnTarget.disabled = false
      this.startCameraIdleTimer()
      if (!document.hidden && this.autoCaptureEnabledValue && this.autoCaptureUrlValue.trim()) {
        this.startAutoCapture(sessionId)
      } else {
        this.setGuideState("idle", "Tap Take Photo when ready")
      }
    } catch (err) {
      if (sessionId !== this.captureSessionId) return
      this.stopStream()
      this.startBtnTarget.classList.remove("d-none")
      this.snapBtnTarget.classList.add("d-none")
      if (!eventOrOptions.automatic) this.fileInputTarget.click()
    } finally {
      if (sessionId === this.captureSessionId) this.starting = false
    }
  }

  async openCamera(sessionId) {
    try {
      return await navigator.mediaDevices.getUserMedia({
        video: { facingMode: { ideal: "environment" }, width: { ideal: 1920 }, height: { ideal: 1080 } },
        audio: false
      })
    } catch (err) {
      if (sessionId !== this.captureSessionId || err.name === "NotAllowedError") throw err
      return navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" }, audio: false })
    }
  }

  async playCamera(video) {
    // A transferred track can still be live while playback never starts.
    let timer
    try {
      const timeout = new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error("Camera playback stalled")), 4000)
      })
      await Promise.race([video.play(), timeout])
      if (video.readyState < 2 || !video.videoWidth || !video.videoHeight) {
        throw new Error("No camera frame")
      }
    } finally {
      clearTimeout(timer)
    }
  }

  startLivePreview() {
    // Safari can supply frames to drawImage while the video layer stays black
    // after the Turbo swap. Mirror the uncropped stream with the same CSS cover.
    const video = this.videoTarget
    const canvas = this.livePreviewTarget
    const ctx = canvas.getContext("2d")
    if (!ctx) return
    let lastDraw = -Infinity
    const draw = now => {
      if (!this.stream) return
      if (now - lastDraw >= 40 && video.readyState >= 2 && video.videoWidth && video.videoHeight) {
        const scale = Math.min(1, 960 / Math.max(video.videoWidth, video.videoHeight))
        const width = Math.round(video.videoWidth * scale)
        const height = Math.round(video.videoHeight * scale)
        if (canvas.width !== width) canvas.width = width
        if (canvas.height !== height) canvas.height = height
        ctx.drawImage(video, 0, 0, width, height)
        lastDraw = now
      }
      this.previewFrame = requestAnimationFrame(draw)
    }
    draw(performance.now())
  }

  async capture() {
    if (!this.stream || this.committing || this.videoTarget.readyState < 2) return
    const sessionId = ++this.captureSessionId
    this.stopAutoCapture()
    clearTimeout(this.cameraIdleTimer)
    this.cameraIdleTimer = null
    this.committing = true
    this.snapBtnTarget.disabled = true
    this.setGuideState("checking", "Taking photo…")
    try {
      const crop = this.currentCrop()
      if (!crop) throw new Error("Camera unavailable")
      this.drawCandidate(this.canvasTarget, crop)
      const blob = await jpeg(this.canvasTarget, 0.88)
      if (sessionId === this.captureSessionId) this.attachPhoto(blob)
    } catch (err) {
      if (sessionId !== this.captureSessionId) return
      this.committing = false
      this.snapBtnTarget.disabled = false
      this.startCameraIdleTimer()
      this.setGuideState("coaching", "Couldn’t save photo. Tap Take Photo to retry.")
    }
  }

  attachPhoto(blob) {
    const dt = new DataTransfer()
    dt.items.add(new File([blob], "license_front.jpg", { type: "image/jpeg" }))
    this.fileInputTarget.files = dt.files
    this.stopAutoCapture()
    clearTimeout(this.cameraIdleTimer)
    this.cameraIdleTimer = null
    this.committing = true
    this.snapBtnTarget.disabled = true
    this.setGuideState("ready", "ID captured!")
    this.commitTimer = setTimeout(() => this.previewFile(), READY_FLASH_MS)
  }

  previewFile() {
    const file = this.fileInputTarget.files[0]
    if (!file) return
    this.stopStream()
    this.setPreviewUrl(URL.createObjectURL(file))
    this.previewTarget.classList.remove("d-none")
    this.viewportTarget.classList.add("d-none")
    this.snapBtnTarget.classList.add("d-none")
    this.startBtnTarget.classList.add("d-none")
    this.retakeBtnTarget.classList.remove("d-none")
    if (this.hasFrontHeadingTarget) this.showProfile()
    else if (this.hasSkipBtnTarget) this.skipBtnTarget.classList.add("d-none")
  }

  stopStream() {
    this.captureSessionId++
    this.starting = false
    this.committing = false
    cancelAnimationFrame(this.startFrame)
    clearTimeout(this.commitTimer)
    clearTimeout(this.cameraIdleTimer)
    clearTimeout(this.flipIdleTimer)
    this.cameraIdleTimer = null
    this.flipIdleTimer = null
    this.stopAutoCapture()
    this.releaseCamera()
  }

  startCameraIdleTimer() {
    clearTimeout(this.cameraIdleTimer)
    this.cameraIdleTimer = setTimeout(() => this.pauseCameraForInactivity(), CAMERA_IDLE_TIMEOUT_MS)
  }

  pauseCameraForInactivity() {
    if (!this.stream || this.committing) return
    this.stopStream()
    this.startBtnTarget.classList.remove("d-none")
    this.snapBtnTarget.classList.add("d-none")
    this.setGuideState("idle", "Camera paused — tap to resume")
    this.updateAutoStatus("Camera paused after inactivity")
  }

  releaseCamera() {
    cancelAnimationFrame(this.previewFrame)
    if (this.hasLivePreviewTarget) this.livePreviewTarget.width = 0
    const video = this.hasVideoTarget ? this.videoTarget : null
    const stream = this.stream || video?.srcObject
    stream?.getTracks().forEach(track => track.stop())
    this.stream = null
    if (video) {
      video.pause()
      video.srcObject = null
    }
  }

  startAutoCapture(sessionId) {
    this.stopAutoCapture()
    this.cameraStartedAt = performance.now()
    this.lastEvaluatedAt = -Infinity
    this.retryAt = 0
    this.lastHint = null
    this.evalCount = 0
    this.lastModelStatus = ""
    this.consecutiveErrors = 0
    this.canvasTarget.width = FRAME_WIDTH
    this.canvasTarget.height = FRAME_HEIGHT
    this.pollTimer = setInterval(() => {
      try {
        this.autoCaptureTick(sessionId)
      } catch {
        // A failed canvas read should leave the ordinary shutter available.
        this.useManualMode()
      }
    }, POLL_INTERVAL_MS)
    this.scanTimer = setTimeout(() => this.useManualMode(), SCAN_TIMEOUT_MS)
  }

  stopAutoCapture() {
    clearInterval(this.pollTimer)
    clearTimeout(this.scanTimer)
    this.pollTimer = null
    this.scanTimer = null
    this.request?.abort()
    this.request = null
    this.clearCandidates()
    this.prevSample = null
    this.lastEvaluatedSample = null
    if (this.hasCanvasTarget) this.canvasTarget.width = 0
  }

  useManualMode() {
    this.stopAutoCapture()
    this.setGuideState("idle", "Tap Take Photo when ready")
    this.updateAutoStatus("Manual mode")
  }

  clearCandidates() {
    for (const candidate of this.candidates) candidate.canvas.width = 0
    this.candidates.length = 0
  }

  coach(state, text, detail = text) {
    this.clearCandidates()
    this.setGuideState(state, text)
    this.updateLocalGateStatus(detail)
  }

  autoCaptureTick(sessionId) {
    if (sessionId !== this.captureSessionId || !this.stream || this.request || document.hidden) return
    const now = performance.now()
    if (now - this.cameraStartedAt >= SCAN_TIMEOUT_MS || this.evalCount >= MAX_EVALS_PER_SESSION) {
      return this.useManualMode()
    }
    if (now - this.cameraStartedAt < CAMERA_WARMUP_MS || now < this.retryAt) return
    const crop = this.currentCrop()
    if (!crop) return

    const ctx = this.canvasTarget.getContext("2d", { willReadFrequently: true })
    ctx.drawImage(this.videoTarget, crop.sx, crop.sy, crop.sw, crop.sh, 0, 0, FRAME_WIDTH, FRAME_HEIGHT)
    const { sample, brightness, sharpness, card } = analyzeFrame(ctx.getImageData(0, 0, FRAME_WIDTH, FRAME_HEIGHT).data)
    const motion = meanAbsDiff(sample, this.prevSample)
    this.prevSample = sample

    if (brightness < MIN_BRIGHTNESS) return this.coach("coaching", "Move into better light")
    if (!card) return this.coach("idle", "Show the front of your ID")
    if (Number.isFinite(motion) && motion >= STILLNESS_DIFF_THRESHOLD) {
      return this.coach("coaching", "Hold still", `motion=${motion.toFixed(1)}`)
    }
    if (sharpness < MIN_SHARPNESS) return this.coach("checking", "Focusing…", `sharp=${sharpness.toFixed(1)}`)

    while (this.candidates.length && now - this.candidates[0].time > CANDIDATE_COUNT * POLL_INTERVAL_MS) {
      this.candidates.shift().canvas.width = 0
    }
    const canvas = this.candidates.length === CANDIDATE_COUNT
      ? this.candidates.shift().canvas : document.createElement("canvas")
    this.drawCandidate(canvas, crop)
    this.candidates.push({ canvas, sample, sharpness, time: now })

    // Three consecutive frames give two steady frame-to-frame comparisons.
    if (this.candidates.length < CANDIDATE_COUNT) {
      if (!this.lastHint) this.setGuideState("checking", "Hold still")
      return
    }

    const best = this.candidates.reduce((a, b) => a.sharpness > b.sharpness ? a : b)
    const sceneDiff = meanAbsDiff(best.sample, this.lastEvaluatedSample)
    if (!evaluationDue(now - this.lastEvaluatedAt, sceneDiff, this.lastHint === "show_id")) return
    this.evaluateCandidate(best)
  }

  async evaluateCandidate(candidate) {
    if (this.evalCount >= MAX_EVALS_PER_SESSION) return this.useManualMode()
    const request = new AbortController()
    this.request = request
    this.setGuideState("checking", "Checking ID…")
    this.updateLocalGateStatus(`checking · sharp=${candidate.sharpness.toFixed(1)}`)
    let timeout
    try {
      // Both JPEGs come from the same frozen canvas, even on a slow connection.
      const { canvas, sample } = candidate
      const thumb = document.createElement("canvas")
      const factor = Math.min(1, EVAL_MAX_DIMENSION / Math.max(canvas.width, canvas.height))
      thumb.width = Math.round(canvas.width * factor)
      thumb.height = Math.round(canvas.height * factor)
      thumb.getContext("2d").drawImage(canvas, 0, 0, thumb.width, thumb.height)
      const blobs = Promise.all([jpeg(canvas, 0.88), jpeg(thumb, 0.80)])
      this.clearCandidates()
      thumb.width = 0
      const [photo, frame] = await blobs
      if (this.request !== request || document.hidden) return

      const formData = new FormData()
      formData.append("frame", frame, "frame.jpg")
      const headers = { Accept: "application/json" }
      const csrfToken = document.querySelector("meta[name='csrf-token']")?.content
      if (csrfToken) headers["X-CSRF-Token"] = csrfToken

      this.lastEvaluatedAt = performance.now()
      this.lastEvaluatedSample = sample
      this.evalCount++
      timeout = setTimeout(() => request.abort(), REQUEST_TIMEOUT_MS)
      const response = await fetch(this.autoCaptureUrlValue, {
        method: "POST", headers, body: formData, credentials: "same-origin", signal: request.signal
      })
      if (this.request !== request) return
      if (response.redirected || (response.status >= 400 && response.status < 500 && response.status !== 408)) {
        return this.useManualMode()
      }
      if (!response.ok) throw new Error("Check unavailable")
      const data = await response.json()
      if (this.request !== request) return
      if (data.disabled || data.error === "configuration_error" || data.error === "budget_exceeded") {
        return this.useManualMode()
      }
      if (data.error || typeof data.ready !== "boolean") throw new Error("Invalid decision")

      this.consecutiveErrors = 0
      this.lastHint = data.hint
      this.lastModelStatus = this.formatAutoStatus(data)
      this.updateAutoStatus(this.lastModelStatus)
      if (data.ready) {
        this.attachPhoto(photo)
      } else if (this.evalCount >= MAX_EVALS_PER_SESSION) {
        this.useManualMode()
      } else {
        this.setGuideState(data.hint === "show_id" ? "idle" : "coaching", data.message || this.defaultHintText)
      }
    } catch (err) {
      if (this.request !== request) return
      if (++this.consecutiveErrors >= MAX_CONSECUTIVE_ERRORS) return this.useManualMode()
      this.retryAt = performance.now() + 1000 * 2 ** (this.consecutiveErrors - 1)
      this.setGuideState("coaching", "Retrying… You can tap Take Photo")
      this.updateAutoStatus(`Check failed (${this.consecutiveErrors}/${MAX_CONSECUTIVE_ERRORS})`)
    } finally {
      clearTimeout(timeout)
      if (this.request === request) this.request = null
    }
  }

  currentCrop() {
    const video = this.videoTarget
    if (video.readyState < 2 || !video.videoWidth || !video.videoHeight) return null
    return guideCropRect(video, this.guideTarget, GUIDE_CROP_PAD_RATIO)
  }

  drawCandidate(canvas, crop) {
    const scale = Math.min(1, MAX_CAPTURE_DIMENSION / Math.max(crop.sw, crop.sh))
    const width = Math.round(crop.sw * scale)
    const height = Math.round(crop.sh * scale)
    if (canvas.width !== width) canvas.width = width
    if (canvas.height !== height) canvas.height = height
    canvas.getContext("2d").drawImage(this.videoTarget, crop.sx, crop.sy, crop.sw, crop.sh, 0, 0, width, height)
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

  setGuideState(state, text) {
    for (const target of [this.guideTarget, this.hintTarget]) {
      for (const name of ["checking", "coaching", "ready"]) {
        target.classList.toggle(`is-${name}`, state === name)
      }
    }
    if (this.hintTarget.textContent !== text) this.hintTarget.textContent = text
  }

  updateAutoStatus(text) {
    if (!this.hasAutoStatusTarget) return
    this.autoStatusTarget.textContent = text
    this.autoStatusTarget.classList.toggle("d-none", !text)
  }

  formatAutoStatus(data) {
    const s = data.scores || {}
    const parts = [`#${this.evalCount}`, `${Math.round(performance.now() - this.cameraStartedAt)}ms elapsed`]
    if (typeof s.is_front_of_id === "number") parts.push(`front=${Math.round(s.is_front_of_id * 100)}%`)
    if (typeof s.fully_in_frame === "number") parts.push(`frame=${Math.round(s.fully_in_frame * 100)}%`)
    if (typeof s.large_enough === "number") parts.push(`size=${Math.round(s.large_enough * 100)}%`)
    if (typeof s.portrait_clear === "number") parts.push(`clear=${Math.round(s.portrait_clear * 100)}%`)
    if (data.hint) parts.push(`hint=${data.hint}`)
    if (typeof data.duration_ms === "number") parts.push(`${data.duration_ms}ms server`)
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
}
