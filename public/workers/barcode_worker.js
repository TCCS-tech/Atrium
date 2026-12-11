import { loadReader } from "./barcode_reader.js"

let readBarcodes

self.onmessage = async ({ data }) => {
  const { id, type, buffer, width, height, options } = data
  try {
    if (type === "init") {
      readBarcodes = await loadReader(data.version)
      self.postMessage({ id })
      return
    }

    const image = new ImageData(new Uint8ClampedArray(buffer), width, height)
    const start = performance.now()
    const results = await readBarcodes(image, options)
    self.postMessage({
      id,
      text: results.find(result => result.text)?.text || null,
      decodeMs: performance.now() - start
    })
  } catch {
    self.postMessage({ id, error: "decoder_failed" })
  }
}
