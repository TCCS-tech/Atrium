import assert from "node:assert/strict"
import { registerHooks } from "node:module"
import { test } from "node:test"
import { analyzeFrame, evaluationDue } from "../../app/javascript/license_frame.js"

// Resolve the Rails importmap pins in Node, without a JS build or a camera.
const hooks = registerHooks({
  resolve(name, context, next) {
    if (name === "@hotwired/stimulus") return { shortCircuit: true, url: "data:text/javascript,export class Controller{}" }
    if (["license_frame", "barcode_scan", "barcode_decoder"].includes(name)) {
      return { shortCircuit: true, url: new URL(`../../app/javascript/${name}.js`, import.meta.url).href }
    }
    return next(name, context)
  }
})
const { default: PhotoCapture } = await import("../../app/javascript/controllers/photo_capture_controller.js")
const { default: BarcodeScanner } = await import("../../app/javascript/controllers/barcode_scanner_controller.js")
hooks.deregister()

function pixels({ tilt = 0, texture = 0, background = 65, card = true, blur = 0 } = {}) {
  const rgba = new Uint8ClampedArray(320 * 200 * 4)
  for (let y = 0; y < 200; y++) {
    for (let x = 0; x < 320; x++) {
      const dx = x - 160, dy = y - 100
      const edge = Math.min(124 - Math.abs(dx + tilt * dy), 78 - Math.abs(dy - tilt * dx))
      let value = background
      if (card && edge >= 0) {
        value += Math.min(1, (edge + 1) / (blur || 1)) * (125 + (x % 10 < 2 ? -texture : 0))
      }
      const offset = (320 * y + x) * 4
      rgba.fill(value, offset, offset + 3)
      rgba[offset + 3] = 255
    }
  }
  return rgba
}

test("card check tolerates tilt and separates sharp detail from a blurred edge", () => {
  assert.equal(analyzeFrame(pixels({ card: false })).card, false)
  assert.equal(analyzeFrame(pixels({ tilt: 0.18 })).card, true)
  assert.ok(analyzeFrame(pixels({ texture: 60 })).sharpness > 45)
  const blurred = analyzeFrame(pixels({ blur: 10 }))
  assert.equal(blurred.card, true)
  assert.ok(blurred.sharpness < 45)
})

test("even a changed scene respects the minimum interval and idle scenes get retried", () => {
  assert.equal(evaluationDue(749, 20, false), false)
  assert.equal(evaluationDue(750, 3, false), true)
  assert.equal(evaluationDue(1499, 0, false), false)
  assert.equal(evaluationDue(1500, 0, false), true)
  assert.equal(evaluationDue(3999, 5, true), false)
  assert.equal(evaluationDue(4000, 0, true), true)
})

function target() {
  const classes = new Set()
  return {
    classList: {
      add: name => classes.add(name),
      remove: name => classes.delete(name),
      toggle: (name, on) => on ? classes.add(name) : classes.delete(name),
      contains: name => classes.has(name)
    },
    focus() {}, removeAttribute() {}
  }
}

function canvas() {
  return {
    getContext() {
      return {
        drawImage: source => { this.frame = source.frame },
        getImageData: () => ({ data: this.frame.pixels })
      }
    },
    toBlob(callback, type) {
      const blob = new Blob([`${this.frame.id}@${this.width}`], { type })
      queueMicrotask(() => callback(blob))
    }
  }
}

function globalsForTest(t) {
  const original = new Map()
  function fake(name, value) {
    original.set(name, Object.getOwnPropertyDescriptor(globalThis, name))
    Object.defineProperty(globalThis, name, { value, configurable: true, writable: true })
  }
  t.after(() => {
    for (const [name, descriptor] of original) {
      if (descriptor) Object.defineProperty(globalThis, name, descriptor)
      else delete globalThis[name]
    }
  })
  return fake
}

function scanner(t) {
  const c = new PhotoCapture()
  c.initialize()
  t.mock.timers.enable({ apis: ["setTimeout", "setInterval"] })
  let now = 0
  t.mock.method(performance, "now", () => now)
  t.after(() => {
    c.stopStream()
    c.revokePreviewUrl()
  })
  const fake = globalsForTest(t)
  fake("document", { hidden: false, createElement: canvas, querySelector: () => null })
  fake("cancelAnimationFrame", () => {})
  fake("requestAnimationFrame", fn => { c.nextFrame = fn; return 1 })
  fake("window", { removeEventListener() {} })
  fake("DataTransfer", class {
    files = []
    items = { add: file => this.files.push(file) }
  })
  fake("fetch", () => assert.fail("Unexpected request"))
  fake("navigator", { mediaDevices: { getUserMedia: () => new Promise(() => {}) } })
  for (const name of PhotoCapture.targets) c[name + "Target"] = target()
  Object.assign(c, {
    hasCanvasTarget: true, hasVideoTarget: true, hasSkipBtnTarget: true,
    canvasTarget: canvas(), stream: { getTracks: () => [] },
    fileInputTarget: { files: [], set value(v) { if (v === "") this.files = [] } },
    videoTarget: {
      readyState: 4, videoWidth: 1920, videoHeight: 1080, pause() {},
      getBoundingClientRect: () => ({ left: 0, top: 0, width: 480, height: 300 })
    }
  })
  c.guideTarget.getBoundingClientRect = () => ({ left: 53, top: 32, width: 374, height: 236 })
  c.startAutoCapture(0)
  c.tick = (id, options = {}) => {
    c.videoTarget.frame = { id, pixels: pixels(options) }
    now += 200
    t.mock.timers.tick(200)
  }
  return c
}

const flush = () => new Promise(resolve => setImmediate(resolve))
const decision = data => ({ ok: true, status: 200, json: async () => data })

test("dark, blank and blurry scenes stay local, then the scan expires into manual mode", t => {
  const c = scanner(t)
  let requests = 0
  globalThis.fetch = () => { requests++ }
  for (let i = 0; i < 6; i++) c.tick(i, { card: false, background: 15 })
  assert.match(c.hintTarget.textContent, /light/)
  for (let i = 0; i < 6; i++) c.tick(i, { card: false })
  assert.match(c.hintTarget.textContent, /front/)
  for (let i = 0; i < 6; i++) c.tick(i, { blur: 10 })
  assert.match(c.hintTarget.textContent, /Focusing/)
  t.mock.timers.tick(30000)
  assert.equal(c.pollTimer, null)
  assert.match(c.hintTarget.textContent, /Take Photo/)
  assert.equal(requests, 0)
})

test("selects the sharpest recent frame, attaches before the flash and clears on retake", async t => {
  const c = scanner(t)
  let sent
  globalThis.fetch = async (_, options) => {
    sent = options.body.get("frame")
    return decision({ ready: true })
  }
  for (let i = 1; i <= 5; i++) c.tick(i, { texture: i === 4 ? 60 : 20 })
  await flush()
  assert.equal(await sent.text(), "4@640")
  assert.equal(c.hintTarget.textContent, "ID captured!")
  assert.equal(await c.fileInputTarget.files[0].text(), "4@1600")
  assert.equal(c.candidates.length, 0)
  assert.equal(c.pollTimer, null)
  t.mock.timers.tick(220)
  assert.equal(c.stream, null)
  c.startCamera()
  assert.equal(c.fileInputTarget.files.length, 0)
  assert.equal(c.previewObjectUrl, null)
})

test("manual capture wins over an older evaluation and ignores a double tap", async t => {
  const c = scanner(t)
  let respond
  globalThis.fetch = () => new Promise(resolve => { respond = resolve })
  for (let i = 1; i <= 6; i++) c.tick(i)
  await flush()
  c.tick(7)
  const pending = c.capture()
  c.tick(8)
  await c.capture()
  respond(decision({ ready: true }))
  await pending
  await flush()
  assert.equal(await c.fileInputTarget.files[0].text(), "7@1600")
})

test("manual encoding cannot commit after disconnect or submit an empty file", async t => {
  const c = scanner(t)
  c.tick(1)
  const pending = c.capture()
  const event = new Event("submit", { cancelable: true })
  c.guardSubmission(event)
  assert.ok(event.defaultPrevented)
  c.stopStream()
  await pending
  assert.equal(c.fileInputTarget.files.length, 0)
})

test("timeout and transient errors back off, then restore manual mode", async t => {
  const c = scanner(t)
  let calls = 0
  globalThis.fetch = (_, { signal }) => {
    if (++calls > 1) return decision({ error: "unavailable" })
    return new Promise((resolve, reject) => signal.addEventListener("abort", () => reject(signal.reason)))
  }
  for (let i = 0; i < 5; i++) c.tick(i)
  await flush()
  for (let i = 0; i < 25; i++) c.tick(i)
  await flush()
  assert.equal(c.consecutiveErrors, 1)
  assert.equal(c.retryAt, performance.now() + 1000)
  for (let i = 0; i < 8; i++) c.tick(i)
  await flush()
  assert.equal(calls, 2)
  assert.equal(c.retryAt, performance.now() + 2000)
  for (let i = 0; i < 13; i++) c.tick(i)
  await flush()
  assert.equal(calls, 3)
  assert.equal(c.pollTimer, null)
  assert.match(c.hintTarget.textContent, /Take Photo/)
})

test("permanent configuration failures skip retries and leave manual capture available", async t => {
  const c = scanner(t)
  globalThis.fetch = () => decision({ error: "configuration_error" })
  for (let i = 1; i <= 6; i++) c.tick(i)
  await flush()
  assert.equal(c.pollTimer, null)
  await c.capture()
  assert.equal(c.fileInputTarget.files.length, 1)
})

test("rate-limited 429 response switches immediately to manual mode without retries", async t => {
  const c = scanner(t)
  let calls = 0
  globalThis.fetch = () => {
    calls++
    return { ok: false, status: 429, json: async () => ({ ready: false, disabled: true, error: "rate_limited" }) }
  }
  for (let i = 1; i <= 6; i++) c.tick(i)
  await flush()
  assert.equal(calls, 1)
  assert.equal(c.pollTimer, null)
  assert.match(c.hintTarget.textContent, /Take Photo/)
})

test("budget-exceeded response switches immediately to manual mode without retries", async t => {
  const c = scanner(t)
  let calls = 0
  globalThis.fetch = () => {
    calls++
    return decision({ ready: false, disabled: true, error: "budget_exceeded" })
  }
  for (let i = 1; i <= 6; i++) c.tick(i)
  await flush()
  assert.equal(calls, 1)
  assert.equal(c.pollTimer, null)
  assert.match(c.hintTarget.textContent, /Take Photo/)
})

test("auto-capture stops after the per-session evaluation cap even before the 30s timeout", async t => {
  const c = scanner(t)
  let calls = 0
  globalThis.fetch = () => {
    calls++
    return decision({ ready: false, hint: "move_closer", message: "Move closer" })
  }
  // Alternate texture so sceneDiff triggers evaluations every 800ms (4 ticks).
  for (let i = 1; i <= 80; i++) {
    c.tick(i, { texture: (Math.floor(i / 4) % 2) * 60 })
    await flush()
  }
  assert.equal(calls, 15)
  assert.equal(c.pollTimer, null)
  assert.match(c.hintTarget.textContent, /Take Photo/)
})

test("a forgotten flip-prompt camera is released after 60 seconds of inactivity", t => {
  const { c, track } = flipScreen(t)
  t.mock.timers.tick(60000)
  assert.equal(track.stop.mock.callCount(), 1)
  assert.equal(c.videoTarget.srcObject, null)
})

test("inactivity pauses the active camera after 60 seconds and restores the resume button", async t => {
  const c = frontScanner(t)
  c.stopStream()
  let stopped = 0
  const fresh = { active: true, getTracks: () => [{ stop() { stopped++ } }] }
  navigator.mediaDevices.getUserMedia = async () => fresh
  c.videoTarget.play = async () => {}
  await c.startCamera({ automatic: true })
  assert.equal(c.stream, fresh)
  t.mock.timers.tick(60000)
  assert.equal(stopped, 1)
  assert.equal(c.stream, null)
  assert.equal(c.startBtnTarget.classList.contains("d-none"), false)
  assert.equal(c.snapBtnTarget.classList.contains("d-none"), true)
})

test("a stable card is rechecked after show_id, then a hidden tab stops further checks", async t => {
  const c = scanner(t)
  let calls = 0
  globalThis.fetch = () => {
    calls++
    return decision({ ready: false, hint: "show_id", message: "Show ID" })
  }
  for (let i = 0; i < 5; i++) c.tick(i)
  await flush()
  assert.equal(calls, 1)
  for (let i = 0; i < 19; i++) c.tick(i)
  await flush()
  assert.equal(calls, 1)
  c.tick(20)
  await flush()
  assert.equal(calls, 2)
  document.hidden = true
  c.boundVisibility()
  assert.equal(c.pollTimer, null)
  assert.equal(c.candidates.length, 0)
})

test("an empty registration requires an explicit skip, which cancels capture", t => {
  const c = scanner(t)
  c.skipBtnTarget.classList.add("d-none")
  const event = new Event("submit", { cancelable: true })
  c.guardSubmission(event)
  assert.ok(event.defaultPrevented)
  assert.equal(c.skipBtnTarget.classList.contains("d-none"), false)
  const skip = new Event("submit", { cancelable: true })
  c.form = { requestSubmit: () => c.guardSubmission(skip) }
  c.skipPhoto()
  assert.equal(skip.defaultPrevented, false)
  assert.equal(c.pollTimer, null)
  assert.equal(c.stream, null)
})

test("the guide crop stays centered in native video pixels and hidden guides cannot send a full frame", t => {
  const c = scanner(t)
  const crop = c.currentCrop()
  assert.equal(crop.sx + crop.sw / 2, 960)
  assert.equal(crop.sy + crop.sh / 2, 540)
  assert.ok(crop.sw < 1700 && crop.sh < 1060)
  c.guideTarget.getBoundingClientRect = () => ({ width: 0, height: 0 })
  assert.equal(c.currentCrop(), null)
})

test("barcode lookup keeps the camera live until a failed lookup releases it for retry", () => {
  const c = new BarcodeScanner()
  let stopped = false
  let submitted = 0
  c.stream = { active: true, getTracks: () => [{ stop() { stopped = true } }] }
  c.formTarget = { requestSubmit() { submitted++ } }
  c.hasLicenseNumberTarget = true
  c.licenseNumberTarget = {}
  const scan = () => c.handleBarcode("DLDAQTEST123\nDAJCA")
  scan()
  scan()
  assert.equal(submitted, 1)
  assert.equal(stopped, false)
  assert.equal(c.licenseNumberTarget.value, "TEST123")
  c.lookupFinished({ detail: { success: false } })
  assert.ok(stopped)
  scan()
  assert.equal(submitted, 2)
})

function frontScanner(t) {
  const c = scanner(t)
  c.hasFrontHeadingTarget = c.hasPhoneTarget = true
  c.element = target()
  c.phoneTarget.focus = t.mock.fn()
  c.element.classList.add("is-scanning-front")
  return c
}

function flipScreen(t) {
  const c = frontScanner(t)
  c.stopStream()
  c.hasFlipPromptTarget = c.autoStartValue = c.autoCaptureEnabledValue = true
  c.autoCaptureUrlValue = "/frame-check"
  c.flipPromptTarget.hidden = false
  c.hintTarget.textContent = "Fit the front in the box"
  c.fileInputTarget.form = new EventTarget()
  c.fileInputTarget.form.requestSubmit = () => assert.fail("Premature registration")
  document.addEventListener = window.addEventListener = () => {}
  document.removeEventListener = () => {}
  const track = { stop: t.mock.fn() }
  const stream = { active: true, getTracks: () => [track] }
  c.videoTarget.srcObject = stream
  c.videoTarget.play = t.mock.fn(async () => {})
  c.flipHeadingTarget.focus = t.mock.fn()
  c.frontHeadingTarget.focus = t.mock.fn()
  c.connect()
  return { c, stream, track }
}

test("the flip prompt waits for confirmation, then starts front evaluation once on the handed-off camera", async t => {
  const { c, stream, track } = flipScreen(t)
  assert.equal(c.flipHeadingTarget.focus.mock.callCount(), 1)
  t.mock.timers.tick(35000)
  assert.equal(c.nextFrame, undefined)
  assert.equal(c.videoTarget.play.mock.callCount(), 0)
  assert.equal(track.stop.mock.callCount(), 0)
  assert.ok(!c.pollTimer)
  await Promise.all([c.confirmFlip(), c.confirmFlip()])
  assert.equal(c.flipPromptTarget.hidden, true)
  assert.equal(c.frontHeadingTarget.focus.mock.callCount(), 1)
  assert.equal(c.videoTarget.play.mock.callCount(), 1)
  assert.equal(c.stream, stream)
  assert.ok(c.pollTimer)
  c.disconnect()
  assert.equal(track.stop.mock.callCount(), 1)
})

test("skipping from the flip prompt releases the camera and goes directly to the profile", async t => {
  const { c, track } = flipScreen(t)
  c.skipPhoto()
  assert.equal(c.flipPromptTarget.hidden, true)
  assert.equal(c.element.classList.contains("is-scanning-front"), false)
  assert.equal(c.phoneTarget.focus.mock.callCount(), 1)
  assert.equal(track.stop.mock.callCount(), 1)
  assert.equal(c.videoTarget.srcObject, null)
  await c.confirmFlip()
  assert.equal(c.videoTarget.play.mock.callCount(), 0)
  assert.ok(!c.pollTimer)
})

test("leaving during the flip prompt closes the pending stream without evaluating an image", t => {
  const { c, track } = flipScreen(t)
  c.disconnect()
  assert.equal(track.stop.mock.callCount(), 1)
  assert.equal(c.videoTarget.srcObject, null)
  assert.ok(!c.pollTimer)
})

test("a front capture advances to the profile with the file intact, then retake returns to the guide", async t => {
  const c = frontScanner(t)
  globalThis.fetch = () => decision({ ready: true })
  for (let i = 1; i <= 5; i++) c.tick(i)
  await flush()
  t.mock.timers.tick(220)
  assert.equal(c.element.classList.contains("is-scanning-front"), false)
  assert.equal(c.fileInputTarget.files.length, 1)
  assert.equal(c.phoneTarget.focus.mock.callCount(), 1)
  assert.equal(c.stream, null)
  c.startCamera()
  assert.ok(c.element.classList.contains("is-scanning-front"))
  assert.equal(c.fileInputTarget.files.length, 0)
  assert.equal(c.skipBtnTarget.classList.contains("d-none"), false)
})

test("correcting a rejected phone number keeps the photo and returns focus to the number", t => {
  const c = frontScanner(t)
  const photo = new File(["test"], "license_front.jpg")
  c.fileInputTarget.files = [photo]
  c.phoneErrorTarget.textContent = "Phone has already been taken"
  c.phoneTarget.setAttribute = t.mock.fn()
  c.registrationFinished({ detail: { fetchResponse: { statusCode: 422 } } })
  assert.equal(c.phoneTarget.focus.mock.callCount(), 1)
  c.clearPhoneError()
  assert.equal(c.phoneErrorTarget.textContent, "")
  assert.equal(c.fileInputTarget.files[0], photo)
})

test("skipping the front photo reveals the profile without submitting it", t => {
  const c = frontScanner(t)
  c.form = { requestSubmit: () => assert.fail("Premature registration") }
  c.skipPhoto()
  assert.equal(c.element.classList.contains("is-scanning-front"), false)
  assert.equal(c.stream, null)
  const event = new Event("submit", { cancelable: true })
  c.guardSubmission(event)
  assert.equal(event.defaultPrevented, false)
  c.startCamera()
  assert.equal(c.skipping, false)
})

test("the front preview draws live frames from the original barcode camera without reopening it", async t => {
  const c = frontScanner(t)
  c.stopStream()
  c.hasLivePreviewTarget = true
  c.livePreviewTarget = canvas()
  c.videoTarget.play = async () => {}
  c.videoTarget.frame = { id: 1 }
  document.removeEventListener = () => {}
  document.getElementById = id => id === "kiosk-front-camera" ? c.videoTarget : null

  const barcode = new BarcodeScanner()
  let stops = 0
  const stream = { active: true, getTracks: () => [{ stop() { stops++ } }] }
  barcode.stream = stream
  barcode.lookingUp = true
  barcode.hasVideoTarget = true
  barcode.videoTarget = { srcObject: stream, pause() {} }
  barcode.disconnect()
  assert.equal(stops, 0)
  assert.equal(barcode.videoTarget.srcObject, null)
  assert.equal(c.videoTarget.srcObject, stream)
  await c.startCamera({ automatic: true })
  assert.equal(c.stream, stream)
  assert.equal(c.livePreviewTarget.frame.id, 1)
  assert.equal(c.livePreviewTarget.width, 960)
  c.videoTarget.frame = { id: 2 }
  c.nextFrame(50)
  assert.equal(c.livePreviewTarget.frame.id, 2)
  c.skipPhoto()
  assert.equal(stops, 1)
  assert.equal(c.livePreviewTarget.width, 0)
})

test("a stalled camera handoff falls back to a new stream", async t => {
  const c = frontScanner(t)
  c.stopStream()
  let stopped = false
  c.videoTarget.srcObject = { active: true, getTracks: () => [{ stop() { stopped = true } }] }
  const fresh = { getTracks: () => [] }
  navigator.mediaDevices.getUserMedia = async () => fresh
  c.videoTarget.play = () => c.videoTarget.srcObject === fresh ? Promise.resolve() : new Promise(() => {})
  const startup = c.startCamera({ automatic: true })
  t.mock.timers.tick(4000)
  await startup
  assert.ok(stopped)
  assert.equal(c.stream, fresh)
  assert.equal(c.snapBtnTarget.disabled, false)
})

test("a returning visitor releases the barcode camera when there is no front step", t => {
  scanner(t)
  document.removeEventListener = () => {}
  document.getElementById = () => null
  const barcode = new BarcodeScanner()
  let stops = 0
  barcode.stream = { active: true, getTracks: () => [{ stop() { stops++ } }] }
  barcode.lookingUp = true
  barcode.disconnect()
  assert.equal(stops, 1)
  assert.equal(barcode.stream, null)
})

test("continuous reads keep 720p through a slow scan and submit immediately with the camera live", async t => {
  const fake = globalsForTest(t)
  t.mock.timers.enable({ apis: ["setTimeout", "setInterval"] })
  const c = new BarcodeScanner()
  let next, submitted = 0, reads = 0, now = 100
  t.mock.method(performance, "now", () => now)
  const reports = []
  fake("document", { hidden: false, createElement: canvas, querySelector: () => null })
  fake("window", { location: { pathname: "/kiosk" }, navigator: {} })
  fake("fetch", async (_, options) => reports.push(JSON.parse(options.body)))
  c.hasVideoTarget = c.hasGuideTarget = true
  c.guideTarget = { dataset: {}, getBoundingClientRect: () => ({ left: 19.2, top: 54, width: 441.6, height: 192 }) }
  const probe = new Uint8ClampedArray(256 * 96 * 4).fill(210)
  c.videoTarget = {
    readyState: 4, videoWidth: 720, videoHeight: 1280, frame: { pixels: probe },
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 480, height: 300 }),
    requestVideoFrameCallback(fn) { next = fn; return 1 },
    cancelVideoFrameCallback() { next = null }
  }
  const changes = []
  const track = new EventTarget()
  track.stop = () => assert.fail("Camera released before lookup")
  track.getCapabilities = () => ({ focusMode: ["continuous"] })
  track.applyConstraints = async options => changes.push(options)
  let constraints
  track.getConstraints = () => constraints
  fake("navigator", { mediaDevices: { async getUserMedia({ video }) {
    constraints = video
    return { active: true, getTracks: () => [track], getVideoTracks: () => [track] }
  } } })
  c.videoTarget.play = async () => {}
  c.videoTarget.setAttribute = () => {}
  c.formTarget = { requestSubmit() { submitted++ } }
  c.decoder = {
    close() {},
    async decode(image, options) {
      reads++
      assert.equal(options.tryHarder, true)
      assert.equal(options.tryRotate, reads % 5 === 0)
      now += 4
      return { decodeMs: 4, text: reads === 184 ? "DLDAQTEST123\nDCSMIDDLETON" : null }
    }
  }
  c.resetMetrics()
  c.scanning = true
  c.wasmLoadMs = 35
  c.cameraSession = Symbol()
  await c.startCameraStream(c.cameraSession)
  assert.equal(constraints.width.ideal, 1280)
  assert.equal(constraints.height.ideal, 720)
  assert.equal(constraints.frameRate.ideal, 30)
  c.decodeLoopStartedAt = now
  c.startCanvasScanLoop(c.cameraSession)
  // Stay idle beyond the old six-second resolution switch, then present a barcode.
  for (let frame = 1; frame <= 184; frame++) {
    if (frame === 184) {
      for (let i = 0; i < probe.length; i += 32) probe.fill(10, i, i + 16)
    }
    now = c.decodeLoopStartedAt + frame * 1000 / 30
    await next(now)
    assert.equal(reads, frame)
  }
  assert.deepEqual(changes, [{ ...constraints, advanced: [{ focusMode: "continuous" }] }])
  assert.equal(next, null)
  assert.equal(c.guideTarget.dataset.state, "success")
  assert.equal(submitted, 1)
  t.mock.timers.tick(500)
  assert.equal(submitted, 1)
  assert.equal(reports.length, 1)
  assert.equal(reports[0].wasm_load_ms, 35)
  assert.equal(reports[0].metadata.pattern_to_decode_ms, 4)
  assert.equal(reports[0].metadata.scan_mode, "continuous")
  assert.equal(reports[0].metadata.decode_fps, 30)
  assert.equal(reports[0].metadata.strategy, "wide")
  assert.equal(reports[0].metadata.crop_size, "720x432")
  assert.doesNotMatch(JSON.stringify(reports), /TEST123|MIDDLETON/)
})

test("a camera that never plays is released and retried only once", async t => {
  const fake = globalsForTest(t)
  t.mock.timers.enable({ apis: ["setTimeout"] })
  fake("document", { hidden: false })
  let attempts = 0, stopped = 0
  fake("navigator", { mediaDevices: { async getUserMedia() {
    attempts++
    const track = new EventTarget()
    track.stop = () => stopped++
    return { getTracks: () => [track], getVideoTracks: () => [track] }
  } } })
  fake("Worker", class {
    postMessage({ id }) { this.onmessage({ data: { id } }) }
    terminate() {}
  })
  const c = new BarcodeScanner()
  c.hasVideoTarget = c.hasStatusTarget = true
  c.statusTarget = {}
  c.videoTarget = { setAttribute() {}, play: () => new Promise(() => {}), pause() {} }
  const started = c.start()
  await flush()
  t.mock.timers.tick(4000)
  await flush()
  assert.equal(attempts, 2)
  t.mock.timers.tick(4000)
  await started
  assert.equal(stopped, 2)
  assert.equal(c.scanning, false)
  assert.equal(c.videoTarget.srcObject, null)
  assert.match(c.statusTarget.textContent, /try again/)
})

test("a non-ID barcode cannot submit the kiosk form", () => {
  const c = new BarcodeScanner()
  c.formTarget = { requestSubmit() { assert.fail("Submitted a barcode without ID fields") } }
  c.hasStatusTarget = true
  c.statusTarget = {}
  c.reportTelemetry = () => {}
  c.handleBarcode("not an ID")
  assert.match(c.statusTarget.textContent, /standard ID fields/)
})

const ultraWide = { kind: "videoinput", label: "Back Ultra Wide Camera", deviceId: "private-lens-id" }
const triple = { kind: "videoinput", label: "Back Triple Camera", deviceId: "triple" }

function iphoneScanner(t, devices) {
  const fake = globalsForTest(t)
  const c = new BarcodeScanner()
  const requests = [], stopped = [], played = [], reports = []
  const mediaDevices = {
    enumerateDevices: async () => devices,
    async getUserMedia({ video }) {
      requests.push(video)
      const lens = video.deviceId?.exact === ultraWide.deviceId ? ultraWide : triple
      const track = new EventTarget()
      track.label = lens.label
      track.getSettings = () => ({ deviceId: lens.deviceId, frameRate: 30 })
      track.stop = () => stopped.push(lens.label)
      return { active: true, getTracks: () => [track], getVideoTracks: () => [track] }
    }
  }
  fake("navigator", { userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X)", mediaDevices })
  fake("window", { location: { pathname: "/kiosk" }, navigator, removeEventListener() {} })
  fake("document", { querySelector: () => null, removeEventListener() {} })
  fake("fetch", async (_, options) => reports.push(JSON.parse(options.body)))
  c.hasVideoTarget = true
  c.videoTarget = {
    setAttribute() {}, pause() {},
    async play() { played.push(this.srcObject.getVideoTracks()[0].label) }
  }
  c.resetMetrics()
  c.cameraSession = Symbol()
  return { c, mediaDevices, requests, stopped, played, reports }
}

test("iPhone selects only the physical rear Ultra Wide and hands it to front capture", async t => {
  const { c, requests, stopped, played, reports } = iphoneScanner(t, [
    triple, { ...ultraWide, label: "Front Ultra Wide Camera", deviceId: "front" },
    { ...ultraWide, label: "Back Dual Wide Camera", deviceId: "dual" }, ultraWide
  ])
  await c.startCameraStream(c.cameraSession)
  assert.equal(requests.length, 1)
  assert.deepEqual(requests[0].deviceId, { exact: ultraWide.deviceId })
  assert.equal(requests[0].width.ideal, 1280)
  assert.equal(requests[0].frameRate.ideal, 30)
  assert.deepEqual(played, [ultraWide.label])
  const stream = c.stream
  const front = {}
  document.getElementById = () => front
  c.formTarget = { requestSubmit() {} }
  c.handleBarcode("DLDAQTEST123")
  c.disconnect()
  assert.equal(front.srcObject, stream)
  assert.deepEqual(stopped, [])
  assert.equal(reports[0].camera_label, ultraWide.label)
  assert.equal(reports[0].metadata.camera_selection, "ultra_wide")
  assert.ok(!JSON.stringify(reports).includes(ultraWide.deviceId))
})

test("first permission grant reveals lenses before the preview plays", async t => {
  const { c, mediaDevices, requests, stopped, played } = iphoneScanner(t, [])
  mediaDevices.enumerateDevices = async () => requests.length ? [triple, ultraWide] : [{ kind: "videoinput", label: "" }]
  await c.startCameraStream(c.cameraSession)
  assert.equal(requests.length, 2)
  assert.deepEqual(stopped, [triple.label])
  assert.deepEqual(played, [ultraWide.label])
  assert.equal(c.cameraMeta.selection, "ultra_wide")
  c.stop()
})

test("hidden lens labels keep the original rear stream without a restart", async t => {
  const { c, requests, stopped, played } = iphoneScanner(t, [triple, { ...ultraWide, label: "" }])
  await c.startCameraStream(c.cameraSession)
  assert.equal(requests.length, 1)
  assert.equal(c.cameraMeta.selection, "automatic")
  assert.deepEqual(stopped, [])
  assert.deepEqual(played, [triple.label])
  c.stop()
})

test("a rejected exact lens falls back to 720p and a denied permission is never retried", async t => {
  const { c, mediaDevices, requests, played } = iphoneScanner(t, [ultraWide])
  const open = mediaDevices.getUserMedia
  mediaDevices.getUserMedia = async options => {
    if (options.video.deviceId) throw new DOMException("Unavailable", "OverconstrainedError")
    return open(options)
  }
  await c.startCameraStream(c.cameraSession)
  assert.equal(requests[0].height.ideal, 720)
  assert.equal(c.cameraMeta.selection, "fallback")
  assert.deepEqual(played, [triple.label])
  c.stop()
  c.cameraSession = Symbol()
  let calls = 0
  mediaDevices.getUserMedia = async () => {
    calls++
    throw new DOMException("Denied", "NotAllowedError")
  }
  await assert.rejects(c.startCameraStream(c.cameraSession), { name: "NotAllowedError" })
  assert.equal(calls, 1)
})

test("cancelling during lens discovery releases the permission stream and never reopens it", async t => {
  const { c, mediaDevices, requests, stopped, played } = iphoneScanner(t, [])
  let finish
  mediaDevices.enumerateDevices = () => requests.length ? new Promise(resolve => { finish = resolve }) : []
  const opening = c.startCameraStream(c.cameraSession)
  await flush()
  c.stop()
  finish([ultraWide])
  await opening
  assert.equal(requests.length, 1)
  assert.deepEqual(stopped, [triple.label])
  assert.deepEqual(played, [])
})
