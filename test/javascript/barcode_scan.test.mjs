import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { readFileSync } from "node:fs"
import { registerHooks } from "node:module"
import { test } from "node:test"
import { BarcodeDecoder, ZXING_VERSION } from "../../app/javascript/barcode_decoder.js"
import { analyzeBarcode, decodeStrategy, drawCrop, parseAamva, PROBE_WIDTH, PROBE_HEIGHT } from "../../app/javascript/barcode_scan.js"
import { guideCropRect } from "../../app/javascript/license_frame.js"
import { loadReader } from "../../public/workers/barcode_reader.js"

test("the local reader decodes a synthetic PDF417 including an ANSI directory and a surname containing IDD", async t => {
  const { ZXING_WASM_SHA256 } = await import(`../../public/wasm/${ZXING_VERSION}/reader/index.js`)
  const wasm = readFileSync(new URL("../../public/wasm/zxing_reader.wasm", import.meta.url))
  assert.equal(createHash("sha256").update(wasm).digest("hex"), ZXING_WASM_SHA256)
  const fetch = t.mock.method(globalThis, "fetch", async url => {
    assert.equal(url, `/wasm/zxing_reader.wasm?v=${ZXING_VERSION}`)
    return new Response(wasm, { headers: { "Content-Type": "application/wasm" } })
  })
  const read = await loadReader(ZXING_VERSION)
  assert.equal(await loadReader(ZXING_VERSION), read)
  assert.equal(fetch.mock.callCount(), 1)
  // Generated with zxing-wasm's PDF417 writer using invented fields only.
  const png = readFileSync(new URL("fixtures/pdf417.png", import.meta.url))
  for (const attempt of [1, 5]) {
    const [result] = await read(png, decodeStrategy(attempt).options)
    const parsed = parseAamva(result.text)
    assert.equal(parsed.licenseNumber, "TEST12345")
    assert.equal(parsed.firstname, "Jane")
    assert.equal(parsed.lastname, "Middleton")
    assert.equal(parsed.dob, "2000-01-01")
    assert.equal(parsed.licenseState, "CA")
  }
})

test("AAMVA recognizes subfiles only at field boundaries, legacy names and alternate separators", () => {
  const parsed = parseAamva("IDDAQFAKEIDDXY123<LF>DCSKIDDER\x1dDCTJOHN ERIC\x1eDBB20000229<CR>DAJma")
  assert.equal(parsed.lastname, "Kidder")
  assert.equal(parsed.firstname, "John")
  assert.equal(parsed.licenseNumber, "FAKEIDDXY123")
  assert.equal(parsed.licenseState, "MA")
  assert.equal(parsed.dob, "2000-02-29")
  const legacy = parseAamva("DLDAAO'NEAL,ANNE-MARIE,A\x1fDBB12/05/1987")
  assert.equal(legacy.firstname, "Anne-Marie")
  assert.equal(legacy.lastname, "O'Neal")
  assert.equal(legacy.dob, "1987-12-05")
  for (const bad of ["02292001", "20001330", "0", "12340101", "0122abcd"]) {
    assert.equal(parseAamva("DBB" + bad).dob, "")
  }
  assert.deepEqual(parseAamva("unrelated DLDAQNOTANID").allFields, {})
})

test("camera crops follow the guide under cover scaling and clip to native pixels", () => {
  const video = { videoWidth: 720, videoHeight: 1280, getBoundingClientRect: () => ({ left: 50, top: 120, width: 480, height: 300 }) }
  const guide = { getBoundingClientRect: () => ({ left: 69.2, top: 174, width: 441.6, height: 192 }) }
  assert.deepEqual(guideCropRect(video, guide, 0.10), { sx: 0, sy: 467, sw: 720, sh: 346 })
  assert.deepEqual(guideCropRect(video, guide, 0.25), { sx: 0, sy: 424, sw: 720, sh: 432 })
  video.videoWidth = 1280
  video.videoHeight = 720
  assert.deepEqual(guideCropRect(video, guide, 0.10), { sx: 4, sy: 84, sw: 1272, sh: 552 })
})

test("fixed-size reads reuse the canvas backing store and never upscale", () => {
  let changes = 0
  const canvas = new Proxy({
    getContext: () => ({ drawImage() {}, getImageData: (...dimensions) => dimensions })
  }, { set(target, key, value) { changes++; target[key] = value; return true } })
  for (let i = 0; i < 2; i++) {
    assert.deepEqual(drawCrop(canvas, {}, { sx: 0, sy: 0, sw: 1920, sh: 1080 }, 1280), [0, 0, 1280, 720])
  }
  assert.equal(changes, 2)
  assert.deepEqual(drawCrop(canvas, {}, { sx: 0, sy: 467, sw: 720, sh: 346 }, 1280), [0, 0, 720, 346])
})

function stripes(period, span = PROBE_WIDTH) {
  const pixels = new Uint8ClampedArray(PROBE_WIDTH * PROBE_HEIGHT * 4).fill(210)
  for (let y = 0; y < PROBE_HEIGHT; y++) {
    for (let x = 0; x < span; x++) {
      const p = (y * PROBE_WIDTH + x) * 4
      if (x % period < period / 2) pixels.fill(50, p, p + 3)
    }
  }
  return pixels
}

test("motion, light and edge density select coaching hints", () => {
  const idle = analyzeBarcode(stripes(0))
  assert.equal(idle.hint, "idle")
  assert.equal(analyzeBarcode(stripes(0).fill(10)).hint, "dark")
  const moving = analyzeBarcode(stripes(8), idle.sample)
  assert.equal(moving.hint, "moving")
  assert.equal(analyzeBarcode(stripes(8, 80)).hint, "small")
  assert.equal(analyzeBarcode(stripes(24)).hint, "focus")
  assert.equal(analyzeBarcode(stripes(8), moving.sample).hint, "reading")
})

test("every read tries harder, with a full rotation and inversion check every fifth frame", () => {
  for (let frame = 1; frame <= 30; frame++) {
    const { name, options } = decodeStrategy(frame)
    const full = frame % 5 === 0
    assert.equal(name, full ? "full" : "wide")
    assert.equal(options.tryHarder, true)
    assert.equal(options.tryRotate, full)
    assert.equal(options.tryInvert, full)
  }
})

const frame = () => ({ width: 1, height: 1, data: new Uint8ClampedArray(4) })

test("the worker handshake loads the bundled WASM before accepting image buffers", async t => {
  const oldSelf = globalThis.self
  const oldImageData = globalThis.ImageData
  t.after(() => {
    globalThis.self = oldSelf
    globalThis.ImageData = oldImageData
  })
  const replies = []
  globalThis.self = { postMessage: message => replies.push(message) }
  globalThis.ImageData = class {
    constructor(data, width, height) { Object.assign(this, { data, width, height }) }
  }
  t.mock.method(globalThis, "fetch", async () => new Response(
    readFileSync(new URL("../../public/wasm/zxing_reader.wasm", import.meta.url)),
    { headers: { "Content-Type": "application/wasm" } }
  ))
  await import("../../public/workers/barcode_worker.js")
  await self.onmessage({ data: { type: "init", id: 1, version: ZXING_VERSION } })
  assert.deepEqual(replies.shift(), { id: 1 })
  await self.onmessage({ data: {
    type: "decode", id: 2, width: 100, height: 100,
    buffer: new ArrayBuffer(40000), options: decodeStrategy(1).options
  } })
  assert.equal(replies[0].id, 2)
  assert.equal(replies[0].text, null)
  assert.ok(replies[0].decodeMs >= 0)
})

async function fakeDecoder(t) {
  const original = globalThis.Worker
  globalThis.Worker = class {
    postMessage({ type, id }) {
      this.id = id
      if (type === "init") this.reply(id)
    }
    reply(id, text) { this.onmessage({ data: { id, text } }) }
    terminate() { this.terminated = true }
  }
  const decoder = new BarcodeDecoder()
  t.after(() => {
    decoder.close()
    globalThis.Worker = original
  })
  await decoder.start()
  return decoder
}

test("stale replies never resolve another request and close cancels a pending read", async t => {
  const decoder = await fakeDecoder(t)
  const worker = decoder.worker
  const lastId = worker.id
  const first = decoder.decode(frame(), {})
  assert.equal(await decoder.decode(frame(), {}), null)
  worker.reply(lastId, "late")
  worker.reply(worker.id, "current")
  assert.equal((await first).text, "current")
  const pending = decoder.decode(frame(), {})
  decoder.close()
  worker.reply(worker.id, "too late")
  assert.equal(await pending, null)
  assert.ok(worker.terminated)
})

test("a stalled worker is replaced and a late error cannot kill its replacement", async t => {
  t.mock.timers.enable({ apis: ["setTimeout"] })
  const decoder = await fakeDecoder(t)
  const stalled = decoder.worker
  const pending = decoder.decode(frame(), {})
  t.mock.timers.tick(1500)
  assert.equal(await pending, null)
  assert.ok(stalled.terminated)
  const replacement = decoder.worker
  const retry = decoder.decode(frame(), {})
  stalled.onerror()
  stalled.reply(stalled.id, "stale")
  replacement.reply(replacement.id, "success")
  assert.equal((await retry).text, "success")
})

test("repeated worker failure falls back to the local reader on the next frame", async t => {
  const hooks = registerHooks({
    resolve(name, context, next) {
      if (name === "/workers/barcode_reader.js") {
        return { shortCircuit: true, url: new URL("../../public" + name, import.meta.url).href }
      }
      return next(name, context)
    }
  })
  t.after(() => hooks.deregister())
  t.mock.method(globalThis, "fetch", async () => new Response(
    readFileSync(new URL("../../public/wasm/zxing_reader.wasm", import.meta.url)),
    { headers: { "Content-Type": "application/wasm" } }
  ))
  const decoder = await fakeDecoder(t)
  for (let i = 0; i < 2; i++) {
    const pending = decoder.decode(frame(), {})
    decoder.worker.onerror()
    assert.equal(await pending, null)
  }
  assert.equal(decoder.worker, null)
  const png = readFileSync(new URL("fixtures/pdf417.png", import.meta.url))
  const result = await decoder.decode(png, decodeStrategy(1).options)
  assert.equal(parseAamva(result.text).lastname, "Middleton")
})
