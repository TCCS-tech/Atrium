import { Controller } from "@hotwired/stimulus"

// Scans PDF417 barcodes on the back of US driver's licenses (AAMVA standard).
// Uses ZXing-C++ WebAssembly via the `barcode-detector` ESM ponyfill (no build step)
// for fast, reliable PDF417 decoding on iOS Safari, iPadOS, Android, and desktop.
export default class extends Controller {
  static targets = [
    "video", "status", "form", "photoInput",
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
    this.scanTimer = null
    this.detectorPromise = null
    this.worker = null
    this.workerFailed = false
    this.pendingWorkerResolve = null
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
    if (this.worker) {
      this.worker.terminate()
      this.worker = null
    }
  }

  async start() {
    if (this.scanning || this.lookingUp) return
    this.scanning = true
    const session = this.cameraSession = Symbol()
    this.frameCount = 0
    this.updateStatus("Starting camera...", "info")
    this.toggleButtons(true)

    try {
      this.scanStartedAt = performance.now()
      this.totalDecodeMs = 0
      this.wasmLoadMs = null
      this.cameraReadyMs = null
      this.cameraMeta = {}

      this.initWorker()
      const wasmStart = performance.now()
      const readerPromise = this.worker
        ? Promise.resolve(null).then(() => { this.wasmLoadMs = 0; return null })
        : this.getReader().then((fn) => {
            this.wasmLoadMs = Math.round(performance.now() - wasmStart)
            return fn
          })

      await this.startCameraStream(session)
      if (session !== this.cameraSession) return
      this.cameraReadyMs = Math.round(performance.now() - this.scanStartedAt)

      this.updateStatus("Camera active — initializing barcode decoder...", "info")
      this.renderDiagnostics({ phase: "initializing" })

      const readBarcodes = await readerPromise
      if (session !== this.cameraSession) return

      this.decodeLoopStartedAt = performance.now()
      this.telemetryReported = false
      this.lastVideoSize = null
      this.lastSharpness = null
      this.lastTransferLabel = null
      this.startCanvasScanLoop(readBarcodes)
    } catch (err) {
      if (session !== this.cameraSession) return
      console.error("[BarcodeScanner]", err)
      this.reportTelemetry("error", {
        source: "live_camera",
        error_message: `${err.name || "Error"}: ${err.message || err}`
      })
      this.updateStatus(`Scanner error: ${err.message || err.name}. Try "Scan from Photo" or sign in by phone.`, "warning")
      this.stop()
    }
  }

  initWorker() {
    if (this.worker || this.workerFailed) return
    try {
      this.worker = new Worker("/workers/barcode_worker.js", { type: "module" })
      this.worker.onmessage = (event) => {
        if (this.pendingWorkerResolve) {
          const resolve = this.pendingWorkerResolve
          this.pendingWorkerResolve = null
          resolve(event.data)
        }
      }
      this.worker.onerror = (err) => {
        console.warn("[BarcodeScanner] Worker error, falling back to main thread:", err.message)
        this.workerFailed = true
        if (this.worker) {
          this.worker.terminate()
          this.worker = null
        }
        if (this.pendingWorkerResolve) {
          const resolve = this.pendingWorkerResolve
          this.pendingWorkerResolve = null
          resolve({ error: "worker_fallback" })
        }
      }
    } catch (_) {
      this.workerFailed = true
      this.worker = null
    }
  }

  async sendFrameToWorker(video, roiMode, options, canvas, ctx) {
    const grabStart = performance.now()
    const { imageData, canvasSize, videoSize } = this.grabCanvasImageData(video, roiMode, canvas, ctx)
    const grabMs = Math.round(performance.now() - grabStart)

    return new Promise((resolve) => {
      this.pendingWorkerResolve = (data) => resolve({ ...data, grabMs, canvasSize, videoSize, transferType: "ArrayBuffer" })
      const buffer = imageData.data.buffer
      this.worker.postMessage(
        { id: this.frameCount, buffer, width: imageData.width, height: imageData.height, options, wantDiagnostics: true },
        [buffer]
      )
    })
  }

  grabCanvasImageData(video, roiMode, canvas, ctx) {
    const vw = video.videoWidth
    const vh = video.videoHeight

    let sx = 0, sy = 0, sw = vw, sh = vh
    if (roiMode === "ROI-FAST") {
      // Matches the larger .kiosk-barcode-guide window (~64% of frame pixels)
      sx = Math.round(vw * 0.03)
      sy = Math.round(vh * 0.16)
      sw = Math.round(vw * 0.94)
      sh = Math.round(vh * 0.68)
    }

    const scale = Math.min(1, 1280 / Math.max(sw, sh))
    canvas.width = Math.max(1, Math.round(sw * scale))
    canvas.height = Math.max(1, Math.round(sh * scale))
    ctx.drawImage(video, sx, sy, sw, sh, 0, 0, canvas.width, canvas.height)

    return {
      imageData: ctx.getImageData(0, 0, canvas.width, canvas.height),
      canvasSize: `${canvas.width}x${canvas.height}`,
      videoSize: `${vw}x${vh}`
    }
  }

  stop({ keepCamera = false } = {}) {
    this.cameraSession = null
    if (this.startFrame) cancelAnimationFrame(this.startFrame)
    if (this.scanning && !this.telemetryReported && this.frameCount > 0) {
      this.reportTelemetry("abandoned", { source: "live_camera" })
    }
    this.scanning = false
    this.inFlight = false
    this.toggleButtons(false)

    if (this.scanTimer) {
      clearTimeout(this.scanTimer)
      this.scanTimer = null
    }

    if (this.videoFrameHandle && this.hasVideoTarget && typeof this.videoTarget.cancelVideoFrameCallback === "function") {
      try { this.videoTarget.cancelVideoFrameCallback(this.videoFrameHandle) } catch (_) {}
      this.videoFrameHandle = null
    }

    if (this.rafHandle) {
      cancelAnimationFrame(this.rafHandle)
      this.rafHandle = null
    }

    if (keepCamera) return
    if (this.stream) {
      this.stream.getTracks().forEach((track) => track.stop())
      this.stream = null
    }

    if (this.hasVideoTarget) {
      this.videoTarget.pause()
      this.videoTarget.srcObject = null
    }
  }

  // Fallback: decode PDF417 from a high-resolution still photo taken with native iOS/Android camera
  async scanPhoto(event) {
    const file = event.target.files?.[0]
    if (!file || this.lookingUp) return

    this.stop()
    this.updateStatus("Analyzing ID barcode photo...", "info")
    const photoStart = performance.now()

    try {
      const readBarcodes = await this.getReader()
      const results = await readBarcodes(file, {
        formats: ["PDF417"],
        textMode: "Plain",
        tryHarder: true,
        tryRotate: true,
        maxNumberOfSymbols: 1
      })

      const durationMs = Math.round(performance.now() - photoStart)
      const match = results.find((r) => r.text)
      if (match) {
        this.reportTelemetry("photo_success", {
          source: "photo_upload",
          duration_ms: durationMs,
          decoder_mode: "photo/main",
          metadata: { file_size: file.size, file_type: file.type }
        })
        this.handleBarcode(match.text, { skipTelemetry: true })
      } else {
        this.reportTelemetry("photo_no_barcode", {
          source: "photo_upload",
          duration_ms: durationMs,
          decoder_mode: "photo/main",
          metadata: { file_size: file.size, file_type: file.type }
        })
        this.updateStatus("No barcode found in photo. Ensure the entire back barcode is sharp and well-lit, or sign in by phone.", "warning")
      }
    } catch (err) {
      console.error("[BarcodeScanner:scanPhoto]", err)
      this.reportTelemetry("error", {
        source: "photo_upload",
        duration_ms: Math.round(performance.now() - photoStart),
        error_message: `${err.name || "Error"}: ${err.message || err}`
      })
      this.updateStatus(`Could not read barcode photo (${err.message || err.name}). Please try again or sign in by phone.`, "warning")
    } finally {
      event.target.value = ""
    }
  }

  async getReader() {
    if (!this.detectorPromise) {
      this.detectorPromise = (async () => {
        // Import pinned ZXing-C++ WebAssembly reader and serve the .wasm binary same-origin
        // from /wasm/zxing_reader.wasm (prevents CORS/fetch failures on older iPads).
        const mod = await import("https://cdn.jsdelivr.net/npm/zxing-wasm@3.1.8/dist/es/reader/index.js")
        if (!mod.readBarcodes) {
          throw new Error("zxing-wasm reader failed to load")
        }
        if (mod.prepareZXingModule) {
          mod.prepareZXingModule({
            overrides: {
              locateFile: (path) => (path.endsWith(".wasm") ? `/wasm/${path}` : path)
            }
          })
        }
        return mod.readBarcodes
      })()
    }
    return this.detectorPromise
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

    // 720p is the sweet spot for live PDF417 scanning on iPad/iPhone (fast grab + autofocus)
    let stream
    try {
      stream = await navigator.mediaDevices.getUserMedia({
        video: {
          facingMode: { ideal: "environment" },
          width: { ideal: 1280 },
          height: { ideal: 720 }
        },
        audio: false
      })
    } catch (err) {
      if (session !== this.cameraSession || err.name === "NotAllowedError") throw err
      stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: "environment" },
        audio: false
      })
    }

    if (session !== this.cameraSession) {
      stream.getTracks().forEach(track => track.stop())
      return
    }
    this.stream = stream

    // Request continuous autofocus when supported and record camera diagnostics
    const track = this.stream.getVideoTracks()[0]
    if (track?.applyConstraints) {
      try {
        await track.applyConstraints({ advanced: [{ focusMode: "continuous" }] })
      } catch (_) {}
    }

    if (session !== this.cameraSession) return
    if (track) {
      const settings = track.getSettings?.() || {}
      const caps = track.getCapabilities?.() || {}
      this.cameraMeta = {
        label: track.label || "Unknown camera",
        facingMode: settings.facingMode || "—",
        fps: settings.frameRate ? Math.round(settings.frameRate) : "—",
        focusMode: settings.focusMode || (caps.focusMode ? caps.focusMode.join("/") : "n/a"),
        zoom: settings.zoom || (caps.zoom ? `${caps.zoom.min}–${caps.zoom.max}x` : "n/a")
      }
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
  }

  startCanvasScanLoop(mainThreadReader) {
    const session = this.cameraSession
    const canvas = document.createElement("canvas")
    const ctx = canvas.getContext("2d", { willReadFrequently: true })
    let fallbackReader = mainThreadReader
    this.inFlight = false

    const fastOptions = {
      formats: ["PDF417"],
      textMode: "Plain",
      tryHarder: true,
      tryRotate: false,
      tryInvert: false,
      tryDenoise: false,
      tryDownscale: true,
      maxNumberOfSymbols: 1
    }

    const thoroughOptions = {
      formats: ["PDF417"],
      textMode: "Plain",
      tryHarder: true,
      tryRotate: true,
      tryInvert: false,
      tryDenoise: false,
      tryDownscale: true,
      maxNumberOfSymbols: 1
    }

    this.updateStatus("Scanning live — hold barcode horizontally inside the box...", "primary")

    const scheduleNext = () => {
      if (!this.scanning) return
      const video = this.videoTarget
      if (typeof video.requestVideoFrameCallback === "function") {
        this.videoFrameHandle = video.requestVideoFrameCallback(onFrame)
      } else {
        this.rafHandle = requestAnimationFrame(onFrame)
      }
    }

    const onFrame = async () => {
      if (session !== this.cameraSession) return
      scheduleNext()

      const video = this.videoTarget
      if (this.inFlight || video.readyState < 2 || video.videoWidth === 0) return

      this.inFlight = true
      this.frameCount += 1

      // 4 out of 5 frames: fast center-ROI crop (no rotation, no tryHarder)
      // Every 5th frame: thorough fallback with rotation enabled in case ID is tilted/vertical
      const isFallback = this.frameCount % 5 === 0
      const roiMode = isFallback ? "FALLBACK-ROT" : "ROI-FAST"
      const options = isFallback ? thoroughOptions : fastOptions

      try {
        let matchText = null
        let grabMs = 0
        let decodeMs = 0
        let canvasSize = ""
        let videoSize = `${video.videoWidth}x${video.videoHeight}`
        let sharpness = null
        let transferLabel = "main"

        if (this.worker) {
          const res = await this.sendFrameToWorker(video, roiMode, options, canvas, ctx)
          if (res.error === "worker_fallback") {
            fallbackReader = fallbackReader || await this.getReader()
          } else if (res.error) {
            throw new Error(res.error)
          } else {
            matchText = res.text
            grabMs = res.grabMs || 0
            decodeMs = res.decodeMs || 0
            canvasSize = res.canvasSize || ""
            videoSize = res.videoSize || videoSize
            sharpness = res.sharpness
            transferLabel = `worker/${res.transferType}`
          }
        }

        if (!this.worker) {
          fallbackReader = fallbackReader || await this.getReader()
          const grabStart = performance.now()
          const grabbed = this.grabCanvasImageData(video, roiMode, canvas, ctx)
          grabMs = Math.round(performance.now() - grabStart)
          canvasSize = grabbed.canvasSize
          videoSize = grabbed.videoSize
          sharpness = this.estimateSharpness(grabbed.imageData)

          const decodeStart = performance.now()
          const results = await fallbackReader(grabbed.imageData, options)
          decodeMs = Math.round(performance.now() - decodeStart)
          const match = results.find((r) => r.text)
          matchText = match ? match.text : null
        }

        if (session !== this.cameraSession) return
        this.totalDecodeMs += decodeMs
        this.lastVideoSize = videoSize
        this.lastSharpness = sharpness
        this.lastTransferLabel = transferLabel

        this.renderDiagnostics({
          phase: matchText ? "acquired" : "scanning",
          videoSize,
          canvasSize,
          mode: `${roiMode} (${transferLabel})`,
          captureMs: grabMs,
          decodeMs,
          avgDecodeMs: Math.round(this.totalDecodeMs / this.frameCount),
          sharpness,
          elapsedMs: Math.round(performance.now() - this.decodeLoopStartedAt)
        })

        if (matchText) {
          this.handleBarcode(matchText)
          return
        }
      } catch (err) {
        if (session !== this.cameraSession) return
        console.error("[BarcodeScanner:detect]", err)
        this.reportTelemetry("error", {
          source: "live_camera",
          error_message: `${err.name || "Error"}: ${err.message || err}`
        })
        this.updateStatus(`Decoder error: ${err.message || err.name}`, "danger")
        this.stop()
        return
      } finally {
        if (session === this.cameraSession) this.inFlight = false
      }
    }

    scheduleNext()
  }

  handleBarcode(rawText, { skipTelemetry = false } = {}) {
    if (this.lookingUp) return
    const parsed = this.parseAamva(rawText)
    if (!skipTelemetry) {
      this.reportTelemetry("success", {
        source: "live_camera",
        metadata: {
          parsed_ok: Boolean(parsed.firstname || parsed.lastname || parsed.licenseNumber),
          state: parsed.licenseState || null
        }
      })
    }
    const valid = Boolean(parsed.firstname || parsed.lastname || parsed.licenseNumber)
    // Stop decoding now. Keep the camera live until the server chooses the next step.
    this.stop({ keepCamera: valid && !this.inspectModeValue && this.stream?.active })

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

  parseAamva(raw) {
    // Split on raw CR/LF/RS/GS/FS as well as ZXing HRI angle-bracket control tokens (<LF>, <CR>, <RS>, etc.)
    const normalized = raw.replace(/<(?:LF|CR|RS|GS|FS|US)>/gi, "\n")
    const lines = normalized.split(/[\r\n\x1e\x1d\x1c]+/)
    const fields = {}

    for (const line of lines) {
      const cleaned = line.trim()
      if (cleaned.length < 4) continue

      // Handle subfile prefix on first field (e.g. "DLDAQD1234567" or "ANSI ...DLDAQ...")
      const dlPrefixIdx = cleaned.search(/(?:DL|ID)D[A-Z]{2}/)
      if (dlPrefixIdx !== -1) {
        const sub = cleaned.slice(dlPrefixIdx + 2)
        const code = sub.slice(0, 3)
        const val = sub.slice(3).trim()
        if (val) fields[code] = val
        continue
      }

      const match = cleaned.match(/^(D[A-Z]{2})(.*)$/)
      if (match) {
        fields[match[1]] = match[2].trim()
      }
    }

    // DAC = First Name, DCT = Given Names, DCS = Family Name, DAA = Full Name (older format)
    let firstname = fields["DAC"] || fields["DCT"] || ""
    let lastname = fields["DCS"] || ""

    if ((!firstname || !lastname) && fields["DAA"]) {
      const parts = fields["DAA"].split(",")
      lastname = lastname || (parts[0] || "").trim()
      firstname = firstname || (parts[1] || "").trim()
    }

    // Format DOB (MMDDYYYY or YYYYMMDD -> YYYY-MM-DD)
    let dob = ""
    const rawDob = (fields["DBB"] || "").replace(/\D/g, "")
    if (rawDob.length === 8) {
      if (rawDob.startsWith("19") || rawDob.startsWith("20")) {
        dob = `${rawDob.slice(0, 4)}-${rawDob.slice(4, 6)}-${rawDob.slice(6, 8)}`
      } else {
        dob = `${rawDob.slice(4, 8)}-${rawDob.slice(0, 2)}-${rawDob.slice(2, 4)}`
      }
    }

    return {
      firstname: this.titleCase(firstname.split(/[\s,]+/)[0] || ""),
      lastname: this.titleCase(lastname),
      dob,
      licenseNumber: fields["DAQ"] || "",
      licenseState: (fields["DAJ"] || "").toUpperCase().slice(0, 2),
      allFields: fields
    }
  }

  // Fast horizontal edge contrast metric across center rows (higher = sharper barcode bars)
  estimateSharpness(imageData) {
    const { data, width, height } = imageData
    const startY = Math.floor(height * 0.35)
    const endY = Math.floor(height * 0.65)
    let sum = 0
    let count = 0

    for (let y = startY; y < endY; y += 8) {
      const rowOffset = y * width * 4
      for (let x = 2; x < width - 2; x += 4) {
        const idx = rowOffset + x * 4
        const prevIdx = idx - 4
        const luma = data[idx] * 0.3 + data[idx + 1] * 0.59 + data[idx + 2] * 0.11
        const prev = data[prevIdx] * 0.3 + data[prevIdx + 1] * 0.59 + data[prevIdx + 2] * 0.11
        sum += Math.abs(luma - prev)
        count += 1
      }
    }

    return count > 0 ? Math.round((sum / count) * 10) / 10 : 0
  }

  renderDiagnostics(info) {
    if (!this.hasDiagnosticsTarget) return

    const lines = [
      `Status: ${info.phase} | Frames tried: ${this.frameCount} | Elapsed: ${info.elapsedMs ?? 0} ms`,
      `Camera: ${this.cameraMeta.label || "—"} (${info.videoSize || "—"} @ ${this.cameraMeta.fps || "—"}fps, focus: ${this.cameraMeta.focusMode || "—"})`,
      `Startup: camera ${this.cameraReadyMs ?? "—"} ms | wasm ${this.wasmLoadMs ?? "loading..."} ms`,
      `Frame: ${info.mode || "—"} ${info.canvasSize || "—"} | grab ${info.captureMs ?? "—"} ms | wasm decode ${info.decodeMs ?? "—"} ms (avg ${info.avgDecodeMs ?? "—"} ms)`,
      `Focus sharpness score: ${info.sharpness ?? "—"} (tip: >15 is crisp; <8 usually means out of focus)`
    ]

    this.diagnosticsTarget.textContent = lines.join("\n")
  }

  reportTelemetry(outcome, extra = {}) {
    this.telemetryReported = true
    try {
      const csrf = document.querySelector("meta[name='csrf-token']")?.content
      const elapsed = this.scanStartedAt ? Math.round(performance.now() - this.scanStartedAt) : null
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

  titleCase(str) {
    if (!str) return ""
    return str.toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase())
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
