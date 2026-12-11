import assert from "node:assert/strict"
import { registerHooks } from "node:module"
import { test } from "node:test"
import { analyzeFrame, evaluationDue } from "../../app/javascript/license_frame.js"

// Resolve the two Rails importmap pins in Node, without a JS build or a camera.
const hooks = registerHooks({
  resolve(name, context, next) {
    if (name === "@hotwired/stimulus") return { shortCircuit: true, url: "data:text/javascript,export class Controller{}" }
    if (name === "license_frame") return { shortCircuit: true, url: new URL("../../app/javascript/license_frame.js", import.meta.url).href }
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

function scanner(t) {
  const c = new PhotoCapture()
  c.initialize()
  t.mock.timers.enable({ apis: ["setTimeout", "setInterval"] })
  let now = 0
  t.mock.method(performance, "now", () => now)
  const original = new Map()
  function fake(name, value) {
    original.set(name, Object.getOwnPropertyDescriptor(globalThis, name))
    Object.defineProperty(globalThis, name, { value, configurable: true, writable: true })
  }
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
  t.after(() => {
    c.stopStream()
    c.revokePreviewUrl()
    for (const [name, descriptor] of original) {
      if (descriptor) Object.defineProperty(globalThis, name, descriptor)
      else delete globalThis[name]
    }
  })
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
  const scan = () => c.handleBarcode("DLDAQTEST123\nDAJCA", { skipTelemetry: true })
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
  c.hasFrontHeadingTarget = true
  c.element = target()
  c.element.classList.add("is-scanning-front")
  return c
}

test("a front capture advances to the profile with the file intact, then retake returns to the guide", async t => {
  const c = frontScanner(t)
  globalThis.fetch = () => decision({ ready: true })
  for (let i = 1; i <= 5; i++) c.tick(i)
  await flush()
  t.mock.timers.tick(220)
  assert.equal(c.element.classList.contains("is-scanning-front"), false)
  assert.equal(c.fileInputTarget.files.length, 1)
  assert.equal(c.stream, null)
  c.startCamera()
  assert.ok(c.element.classList.contains("is-scanning-front"))
  assert.equal(c.fileInputTarget.files.length, 0)
  assert.equal(c.skipBtnTarget.classList.contains("d-none"), false)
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
