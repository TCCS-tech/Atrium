import { prepareZXingModule, readBarcodes } from "https://cdn.jsdelivr.net/npm/zxing-wasm@3.1.8/dist/es/reader/index.js"

// Start compiling/initializing WASM immediately when the worker boots
const ready = prepareZXingModule({
  fireImmediately: true,
  overrides: {
    locateFile: (path) => (path.endsWith(".wasm") ? `/wasm/${path}` : path)
  }
})

function estimateSharpness(imageData) {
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

self.onmessage = async (event) => {
  const { id, buffer, width, height, options, wantDiagnostics } = event.data

  try {
    await ready

    const imageData = new ImageData(new Uint8ClampedArray(buffer), width, height)
    const sharpness = wantDiagnostics ? estimateSharpness(imageData) : null

    const decodeStart = performance.now()
    const results = await readBarcodes(imageData, options)
    const decodeMs = Math.round(performance.now() - decodeStart)

    const match = results.find((r) => r.text)
    self.postMessage({
      id,
      text: match ? match.text : null,
      decodeMs,
      sharpness
    })
  } catch (err) {
    self.postMessage({
      id,
      text: null,
      decodeMs: 0,
      error: err instanceof Error ? err.message : String(err)
    })
  }
}
