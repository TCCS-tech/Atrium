// Public files have a one-year cache lifetime. Bump the worker URL on protocol changes.
export const ZXING_VERSION = "3.1.8"

// Only one frame is in flight. A new session never inherits another scan's reply.
let nextRequestId = 0

export async function loadLocalReader() {
  const ready = import("/workers/barcode_reader.js").then(module => module.loadReader(ZXING_VERSION))
  let timer
  try {
    const timeout = new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error("Barcode reader unavailable")), 8000)
    })
    return await Promise.race([ready, timeout])
  } finally {
    clearTimeout(timer)
  }
}

export class BarcodeDecoder {
  async start() {
    const start = performance.now()
    try {
      const worker = this.worker = new Worker("/workers/barcode_worker.js?v=2", { type: "module" })
      worker.onmessage = ({ data }) => {
        if (worker !== this.worker || !this.pending || data.id !== this.pending.id) return
        if (data.error) this.fail()
        else this.pending.resolve(data)
      }
      worker.onerror = worker.onmessageerror = () => {
        if (worker === this.worker) this.fail()
      }
      await this.request({ type: "init", version: ZXING_VERSION }, [], 5000)
    } catch (error) {
      if (this.closed) throw error
      this.terminate()
      this.reader = await loadLocalReader()
    }
    this.loadMs = Math.round(performance.now() - start)
  }

  async request(message, transfer, timeout) {
    if (this.pending) throw new Error("Barcode request already in flight")
    const id = ++nextRequestId
    const timer = setTimeout(() => this.fail(), timeout)
    try {
      return await new Promise((resolve, reject) => {
        this.pending = { id, resolve, reject }
        this.worker.postMessage({ id, ...message }, transfer)
      })
    } finally {
      clearTimeout(timer)
      this.pending = null
    }
  }

  async decode(image, options) {
    if (this.closed || this.pending) return null
    if (this.worker) {
      const { width, height, data: { buffer } } = image
      try {
        return await this.request({ type: "decode", width, height, buffer, options }, [buffer], 1500)
      } catch {
        this.terminate()
        if (!this.closed) {
          // The transferred buffer is gone. Try a fresh frame after recovery.
          if (this.restarted) this.reader = await loadLocalReader()
          else {
            this.restarted = true
            await this.start()
          }
        }
        return null
      }
    }
    this.reader ||= await loadLocalReader()
    if (this.closed) return null
    const start = performance.now()
    const results = await this.reader(image, options)
    return { text: results.find(result => result.text)?.text, decodeMs: performance.now() - start }
  }

  terminate() {
    this.worker?.terminate()
    this.worker = null
  }

  fail() {
    this.terminate()
    this.pending?.reject(new Error("Barcode worker unavailable"))
  }

  close() {
    this.closed = true
    this.fail()
  }
}
