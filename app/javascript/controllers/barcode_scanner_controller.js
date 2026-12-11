import { Controller } from "@hotwired/stimulus"
import { BarcodeDecoder, loadLocalReader } from "barcode_decoder"
import { analyzeBarcode, COACHING, decodeStrategy, drawCrop, parseAamva, PROBE_HEIGHT, PROBE_WIDTH, thorough } from "barcode_scan"
import { guideCropRect } from "license_frame"

const PLAYBACK_TIMEOUT_MS = 4000
const SCAN_VIDEO = {
  width: { ideal: 1280 },
  height: { ideal: 720 },
  frameRate: { ideal: 30, max: 30 }
}

// Safari may hide labels until the first camera grant. Never guess by list
// position: a front camera or a virtual multi-lens camera can also be wide.
async function rearUltraWide() {
  try {
    const devices = await navigator.mediaDevices.enumerateDevices()
    return devices.find(device => device.kind === "videoinput" && device.deviceId &&
      /^(back|rear) ultra[ -]?wide( angle)? camera$/i.test((device.label || "").trim()))
  } catch {
    return null
  }
}

function matchesLens(stream, lens) {
  const track = stream.getVideoTracks()[0]
  const id = track.getSettings?.().deviceId
  return id ? id === lens.deviceId : track.label === lens.label
}

// Decode PDF417 locally. The visitor lookup owns the decision to switch to front capture.
export default class extends Controller {
  static targets = [
    "video", "guide", "status", "form", "photoInput",
    "firstname", "lastname", "dob", "licenseNumber", "licenseState", "rawPayload",
    "startButton", "stopButton",
    "inspectResult", "inspectFields", "inspectRaw", "diagnostics"
  ]

  static values = {
    autoStart: { type: Boolean, default: true },
    inspectMode: { type: Boolean, default: false }
  }

  connect() {
    this.lookingUp = false
    this.scanning = false
    this.stream = null
    this.frameCount = 0

    this.boundStop = () => this.stop()
    document.addEventListener("turbo:before-cache", this.boundStop)
    window.addEventListener("pagehide", this.boundStop)

    if (this.autoStartValue) {
      this.startFrame = requestAnimationFrame(() => this.start())
    }
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.boundStop)
    window.removeEventListener("pagehide", this.boundStop)
    // Turbo has inserted the first-visit form by the time Stimulus disconnects
    // the barcode scanner. Transfer ownership only to that replacement video.
    if (this.lookingUp && this.stream?.active) {
      const nextVideo = document.getElementById("kiosk-front-camera")
      if (nextVideo && !nextVideo.srcObject) {
        nextVideo.muted = true
        nextVideo.playsInline = true
        nextVideo.srcObject = this.stream
        this.stream = null
      }
    }
    this.stop()
  }

  resetMetrics() {
    this.scanStartedAt = performance.now()
    this.decodeLoopStartedAt = null
    this.frameCount = this.totalDecodeMs = 0
    this.telemetryReported = false
    this.cameraMeta = {}
    this.cameraReadyMs = this.wasmLoadMs = this.firstPatternAt = null
    this.lastVideoSize = this.lastSharpness = this.lastTransferLabel = this.lastStrategy = this.lastCrop = null
  }

  async start(recovering = false) {
    if (this.scanning || this.lookingUp) return
    this.scanning = true
    this.photoSession = null
    this.recovering = recovering === true
    const session = this.cameraSession = Symbol()
    this.resetMetrics()
    this.hint = null
    this.updateStatus(this.recovering ? "Restarting camera…" : "Starting camera…", "info")
    this.toggleButtons(true)
    this.setGuide("idle")

    const decoder = this.decoder = new BarcodeDecoder()
    try {
      await Promise.all([
        decoder.start(),
        this.startCameraStream(session)
      ])
      if (session !== this.cameraSession) return
      this.wasmLoadMs = decoder.loadMs
      this.decodeLoopStartedAt = performance.now()
      this.startCanvasScanLoop(session)
    } catch (err) {
      if (session !== this.cameraSession) return
      if (err.name === "TimeoutError") return this.recoverCamera(session)
      this.reportTelemetry("error", { error_message: err.name })
      this.stop()
      this.updateStatus("Scanner unavailable. Try Scan from Photo or sign in by phone.", "warning")
    }
  }

  recoverCamera(session) {
    if (session !== this.cameraSession) return
    this.reportTelemetry("error", { error_message: "Camera interrupted" })
    this.stop()
    if (!this.recovering && !document.hidden) return this.start(true)
    this.updateStatus("Camera interrupted. Tap Start Scanner to try again.", "warning")
  }

  stop({ keepCamera = false } = {}) {
    this.cameraSession = this.photoSession = null
    clearInterval(this.watchdog)
    this.decoder?.close()
    this.decoder = null
    this.cameraEvents?.abort()
    if (this.startFrame) cancelAnimationFrame(this.startFrame)
    if (this.scanning && !this.telemetryReported && this.frameCount > 0) {
      this.reportTelemetry("abandoned", { source: "live_camera" })
    }
    this.scanning = false
    this.toggleButtons(false)
    if (this.hasVideoTarget && this.videoFrameHandle != null) this.videoTarget.cancelVideoFrameCallback?.(this.videoFrameHandle)
    if (this.rafHandle) cancelAnimationFrame(this.rafHandle)
    this.videoFrameHandle = this.rafHandle = this.startFrame = null
    if (keepCamera) return
    this.stream?.getTracks().forEach(track => track.stop())
    this.stream = null
    if (this.hasVideoTarget) {
      this.videoTarget.pause()
      this.videoTarget.srcObject = null
    }
  }

  async scanPhoto(event) {
    const file = event.target.files?.[0]
    if (!file || this.lookingUp) return
    this.stop()
    this.resetMetrics()
    this.setGuide("idle")
    const session = this.photoSession = Symbol()
    this.updateStatus("Reading barcode photo…", "info")
    const start = performance.now()
    const metadata = { file_size: file.size, file_type: file.type }
    try {
      const read = await loadLocalReader()
      if (session !== this.photoSession) return
      const results = await read(file, thorough)
      if (session !== this.photoSession) return
      const match = results.find(result => result.text)
      const result = {
        source: "photo_upload", duration_ms: Math.round(performance.now() - start),
        decoder_mode: "photo/main", metadata
      }
      if (match) this.handleBarcode(match.text, { photo: result })
      else {
        this.reportTelemetry("photo_no_barcode", result)
        this.updateStatus("No barcode found. Keep the entire back barcode sharp and well-lit.", "warning")
      }
    } catch (err) {
      if (session !== this.photoSession) return
      this.reportTelemetry("error", { source: "photo_upload", error_message: err.name })
      this.updateStatus("Couldn’t read the photo. Try again or sign in by phone.", "warning")
    } finally {
      event.target.value = ""
    }
  }

  async requestCamera(session, video) {
    const stream = await navigator.mediaDevices.getUserMedia({ video, audio: false })
    if (session !== this.cameraSession) {
      stream.getTracks().forEach(track => track.stop())
      return
    }
    this.stream = stream
  }

  async openRearCamera(session) {
    try {
      return await this.requestCamera(session, { ...SCAN_VIDEO, facingMode: { ideal: "environment" } })
    } catch (err) {
      if (session !== this.cameraSession || err.name === "NotAllowedError") throw err
      return this.requestCamera(session, { facingMode: "environment" })
    }
  }

  async openScanCamera(session) {
    // On supported iPhones the physical Ultra Wide lens provides macro focus.
    // Keep the default camera on other devices and after a playback failure.
    if (this.recovering || !/iPhone/i.test(navigator.userAgent) || !navigator.mediaDevices.enumerateDevices) {
      await this.openRearCamera(session)
      return "automatic"
    }

    let lens = await rearUltraWide()
    if (session !== this.cameraSession) return
    if (!lens) {
      // Get permission before probing again. Keep this stream for fallback
      // and do not display it or start decoding until selection is complete.
      await this.openRearCamera(session)
      if (session !== this.cameraSession) return
      lens = await rearUltraWide()
      if (session !== this.cameraSession) return
      if (!lens) return "automatic"

      if (matchesLens(this.stream, lens)) return "ultra_wide"
      this.stream.getTracks().forEach(track => track.stop())
      this.stream = null
    }

    try {
      const video = { ...SCAN_VIDEO, deviceId: { exact: lens.deviceId } }
      await this.requestCamera(session, video)
    } catch (err) {
      if (session !== this.cameraSession || err.name === "NotAllowedError") throw err
      await this.openRearCamera(session)
      return "fallback"
    }
    if (session !== this.cameraSession) return
    return matchesLens(this.stream, lens) ? "ultra_wide" : "unconfirmed"
  }

  async startCameraStream(session) {
    const video = this.videoTarget
    video.muted = true
    video.playsInline = true
    video.autoplay = true
    video.setAttribute("playsinline", "")
    video.setAttribute("webkit-playsinline", "")
    video.setAttribute("muted", "")
    video.setAttribute("autoplay", "")

    const selection = await this.openScanCamera(session)
    if (session !== this.cameraSession) return
    const stream = this.stream
    const track = stream.getVideoTracks()[0]
    this.cameraEvents = new AbortController()
    track.addEventListener("ended", () => this.recoverCamera(session), { signal: this.cameraEvents.signal })
    const settings = track.getSettings?.() || {}
    this.cameraMeta = {
      selection, label: track.label || "Unknown camera", facingMode: settings.facingMode,
      fps: settings.frameRate && Math.round(settings.frameRate), focusMode: settings.focusMode
    }

    video.srcObject = stream
    let timer
    try {
      const timeout = new Promise((_, reject) => {
        timer = setTimeout(() => reject(new DOMException("Camera stalled", "TimeoutError")), PLAYBACK_TIMEOUT_MS)
      })
      await Promise.race([video.play(), timeout])
    } finally {
      clearTimeout(timer)
    }
    if (session !== this.cameraSession) return
    this.cameraReadyMs = Math.round(performance.now() - this.scanStartedAt)
    this.updateStatus("Line up the barcode inside the box", "primary")
    // Autofocus is optional. Never delay the first decode waiting for it.
    try {
      if (track.getCapabilities?.().focusMode?.includes("continuous")) {
        track.applyConstraints({ ...track.getConstraints?.(), advanced: [{ focusMode: "continuous" }] }).catch(() => {})
      }
    } catch {
      // Some camera drivers reject capability queries during startup.
    }
  }

  startCanvasScanLoop(session) {
    const video = this.videoTarget
    const probe = document.createElement("canvas")
    probe.width = PROBE_WIDTH
    probe.height = PROBE_HEIGHT
    const ctx = probe.getContext("2d", { willReadFrequently: true })
    const canvases = {}
    let analysis, crop, previousTime, videoWidth, videoHeight
    let sampleAt = 0, busy = false
    let lastFrame = performance.now()

    this.watchdog = setInterval(() => {
      if (document.hidden) lastFrame = performance.now()
      if (performance.now() - lastFrame >= PLAYBACK_TIMEOUT_MS) this.recoverCamera(session)
    }, 1000)

    const schedule = () => {
      if (video.requestVideoFrameCallback) this.videoFrameHandle = video.requestVideoFrameCallback(onFrame)
      else this.rafHandle = requestAnimationFrame(onFrame)
    }

    const onFrame = async now => {
      if (session !== this.cameraSession) return
      schedule()
      if (document.hidden || video.readyState < 2 || !video.videoWidth || !video.videoHeight) return
      if (!video.requestVideoFrameCallback && video.currentTime === previousTime) return
      previousTime = video.currentTime
      lastFrame = performance.now()
      // Decode every fresh frame the reader can handle. Never queue older frames.
      if (busy) return
      busy = true
      try {
        if (now >= sampleAt || !crop || videoWidth !== video.videoWidth || videoHeight !== video.videoHeight) {
          sampleAt = now + 75
          videoWidth = video.videoWidth
          videoHeight = video.videoHeight
          crop = guideCropRect(video, this.guideTarget, 0.25)
          if (!crop) return

          // Keep the original probe area so hints and first-pattern timings stay comparable.
          const guide = guideCropRect(video, this.guideTarget, 0.10)
          if (guide) {
            ctx.drawImage(video, guide.sx, guide.sy, guide.sw, guide.sh, 0, 0, probe.width, probe.height)
            const pixels = ctx.getImageData(0, 0, probe.width, probe.height).data
            analysis = analyzeBarcode(pixels, analysis?.sample)
            if (analysis.pattern) this.firstPatternAt ??= performance.now()
            this.coach(analysis.hint, now)
          }
        }

        const strategy = decodeStrategy(++this.frameCount)
        const region = strategy.name === "full"
          ? { sx: 0, sy: 0, sw: video.videoWidth, sh: video.videoHeight }
          : crop
        const canvas = canvases[strategy.name] ||= document.createElement("canvas")
        const grabStart = performance.now()
        const image = drawCrop(canvas, video, region, 1280)
        const captureMs = Math.round(performance.now() - grabStart)
        const result = await this.decoder.decode(image, strategy.options)
        if (session !== this.cameraSession || !result) return

        this.totalDecodeMs += result.decodeMs
        this.lastVideoSize = `${video.videoWidth}x${video.videoHeight}`
        this.lastSharpness = analysis?.sharpness
        this.lastTransferLabel = this.decoder.worker ? "worker/ArrayBuffer" : "main"
        this.lastStrategy = strategy.name
        this.lastCrop = `${region.sw}x${region.sh}`
        this.renderDiagnostics({
          phase: result.text ? "acquired" : "scanning",
          videoSize: this.lastVideoSize, canvasSize: `${canvas.width}x${canvas.height}`,
          mode: `${strategy.name} (${this.lastTransferLabel})`,
          captureMs, decodeMs: Math.round(result.decodeMs),
          avgDecodeMs: Math.round(this.totalDecodeMs / this.frameCount),
          sharpness: this.lastSharpness, elapsedMs: Math.round(performance.now() - this.decodeLoopStartedAt)
        })
        if (result.text) this.handleBarcode(result.text)
      } catch (err) {
        if (session !== this.cameraSession) return
        this.reportTelemetry("error", { error_message: err.name })
        this.stop()
        this.updateStatus("Scanner interrupted. Try again or use Scan from Photo.", "warning")
      } finally {
        busy = false
      }
    }
    schedule()
  }

  coach(hint, now) {
    if (hint === this.hint || (this.hint && now - this.hintAt < 450)) return
    this.hint = hint
    this.hintAt = now
    this.setGuide(hint)
    this.updateStatus(...COACHING[hint])
  }

  setGuide(state) {
    if (this.hasGuideTarget) this.guideTarget.dataset.state = state
  }

  handleBarcode(rawText, { photo } = {}) {
    if (this.lookingUp) return
    const parsed = parseAamva(rawText)
    const valid = Boolean(parsed.licenseNumber || (parsed.firstname && parsed.lastname))
    this.reportTelemetry(valid ? (photo ? "photo_success" : "success") : "error", {
      ...photo,
      error_message: valid ? null : "Missing ID fields",
      metadata: { ...photo?.metadata, parsed_ok: valid }
    })
    // Stop decoding now. Keep the camera live until the server chooses the next step.
    this.stop({ keepCamera: valid && !this.inspectModeValue && this.stream?.active })
    if (valid) this.setGuide("success")

    if (this.inspectModeValue) {
      this.renderInspection(parsed, rawText)
      return
    }

    if (!valid) {
      this.updateStatus("Barcode detected, but it did not contain standard ID fields. Please try again or sign in by phone.", "warning")
      return
    }

    if (this.hasFirstnameTarget) this.firstnameTarget.value = parsed.firstname || ""
    if (this.hasLastnameTarget) this.lastnameTarget.value = parsed.lastname || ""
    if (this.hasDobTarget) this.dobTarget.value = parsed.dob || ""
    if (this.hasLicenseNumberTarget) this.licenseNumberTarget.value = parsed.licenseNumber || ""
    if (this.hasLicenseStateTarget) this.licenseStateTarget.value = parsed.licenseState || ""
    if (this.hasRawPayloadTarget) this.rawPayloadTarget.value = rawText

    // Turbo can replace the scanner with the front-photo step for a new visitor.
    this.lookingUp = true
    this.toggleButtons(true)
    this.updateStatus("Barcode scanned. Checking your registration…", "success")
    this.formTarget.requestSubmit()
  }

  lookupFinished(event) {
    if (event.detail.success) return
    this.lookingUp = false
    this.stop()
    this.setGuide("idle")
    this.updateStatus("Couldn’t check your registration. Please scan again.", "warning")
  }

  renderInspection(parsed, rawText) {
    this.updateStatus(`Decoded successfully (${parsed.firstname || "?"} ${parsed.lastname || "?"})`, "success")

    if (this.hasInspectResultTarget) {
      this.inspectResultTarget.classList.remove("d-none")
    }

    if (this.hasInspectFieldsTarget) {
      const rows = [
        ["First Name", parsed.firstname || "—"],
        ["Last Name", parsed.lastname || "—"],
        ["Date of Birth", parsed.dob || "—"],
        ["License / ID #", parsed.licenseNumber || "—"],
        ["State", parsed.licenseState || "—"]
      ]

      const allCodes = Object.entries(parsed.allFields || {})
      if (allCodes.length > 0) {
        rows.push(["All AAMVA Codes", allCodes.map(([k, v]) => `${k}: ${v}`).join(" | ")])
      }

      this.inspectFieldsTarget.innerHTML = ""
      for (const [label, value] of rows) {
        const dt = document.createElement("dt")
        dt.className = "col-sm-4 text-muted"
        dt.textContent = label
        const dd = document.createElement("dd")
        dd.className = "col-sm-8 fw-semibold text-break"
        dd.textContent = value
        this.inspectFieldsTarget.appendChild(dt)
        this.inspectFieldsTarget.appendChild(dd)
      }
    }

    if (this.hasInspectRawTarget) {
      this.inspectRawTarget.textContent = rawText
    }
  }

  renderDiagnostics(info) {
    if (!this.hasDiagnosticsTarget) return

    const lines = [
      `Status: ${info.phase} | Frames tried: ${this.frameCount} | Elapsed: ${info.elapsedMs ?? 0} ms`,
      `Camera: ${this.cameraMeta.label || "—"} · ${this.cameraMeta.selection || "—"} (${info.videoSize || "—"} @ ${this.cameraMeta.fps || "—"}fps, focus: ${this.cameraMeta.focusMode || "—"})`,
      `Startup: camera ${this.cameraReadyMs ?? "—"} ms | wasm ${this.wasmLoadMs ?? "loading..."} ms`,
      `Frame: ${info.mode || "—"} ${info.canvasSize || "—"} | grab ${info.captureMs ?? "—"} ms | wasm decode ${info.decodeMs ?? "—"} ms (avg ${info.avgDecodeMs ?? "—"} ms)`,
      `Guide edge contrast: ${info.sharpness ?? "—"} | First pattern: ${this.firstPatternAt == null ? "—" : Math.round(this.firstPatternAt - this.scanStartedAt) + " ms"}`
    ]

    this.diagnosticsTarget.textContent = lines.join("\n")
  }

  reportTelemetry(outcome, extra = {}) {
    this.telemetryReported = true
    try {
      const csrf = document.querySelector("meta[name='csrf-token']")?.content
      const now = performance.now()
      const elapsed = this.scanStartedAt == null ? null : Math.round(now - this.scanStartedAt)
      const loopMs = this.decodeLoopStartedAt == null ? 0 : now - this.decodeLoopStartedAt
      const avgDecode = this.frameCount > 0 ? Math.round(this.totalDecodeMs / this.frameCount) : null
      const locationInput = document.querySelector("[data-kiosk-location-target='input']")

      const payload = {
        outcome,
        source: extra.source || "live_camera",
        location: locationInput?.value || null,
        duration_ms: extra.duration_ms ?? elapsed,
        camera_ready_ms: this.cameraReadyMs ?? null,
        wasm_load_ms: this.wasmLoadMs ?? null,
        frames_tried: this.frameCount || 0,
        avg_decode_ms: avgDecode,
        last_sharpness: this.lastSharpness ?? null,
        video_resolution: this.lastVideoSize || null,
        camera_label: this.cameraMeta?.label || null,
        decoder_mode: extra.decoder_mode || this.lastTransferLabel || null,
        error_message: extra.error_message ? String(extra.error_message).slice(0, 500) : null,
        metadata: {
          page_path: window.location.pathname,
          standalone_pwa: window.matchMedia?.("(display-mode: standalone)")?.matches || window.navigator.standalone === true,
          screen: `${window.screen?.width || 0}x${window.screen?.height || 0}`,
          fps: this.cameraMeta?.fps || null,
          focus_mode: this.cameraMeta?.focusMode || null,
          camera_selection: this.cameraMeta?.selection || null,
          scan_mode: this.decodeLoopStartedAt == null ? null : "continuous",
          decode_fps: loopMs > 0 ? Math.round(this.frameCount * 10000 / loopMs) / 10 : null,
          strategy: this.lastStrategy,
          crop_size: this.lastCrop,
          first_pattern_ms: this.firstPatternAt == null ? null : Math.round(this.firstPatternAt - this.scanStartedAt),
          pattern_to_decode_ms: outcome === "success" && this.firstPatternAt != null
            ? Math.round(now - this.firstPatternAt) : null,
          ...(extra.metadata || {})
        }
      }

      fetch("/kiosk/scan_telemetry", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          ...(csrf ? { "X-CSRF-Token": csrf } : {})
        },
        credentials: "same-origin",
        keepalive: true,
        body: JSON.stringify(payload)
      }).catch(() => {})
    } catch (_) {}
  }

  updateStatus(message, tone = "secondary") {
    if (!this.hasStatusTarget) return
    this.statusTarget.className = `alert alert-${tone} py-2 small mb-3`
    this.statusTarget.textContent = message
  }

  toggleButtons(active) {
    if (this.hasStartButtonTarget) this.startButtonTarget.classList.toggle("d-none", active)
    if (this.hasStopButtonTarget) this.stopButtonTarget.classList.toggle("d-none", !active)
  }
}
