export const PROBE_WIDTH = 256
export const PROBE_HEIGHT = 96

// Sample horizontal stripes. A PDF417 tends to have many contrasting edges
// across several neighboring rows. Use this for coaching and telemetry only.
export function analyzeBarcode(rgba, previous) {
  const sample = new Uint8Array(PROBE_WIDTH * PROBE_HEIGHT / 4)
  let brightness = 0, motion = 0, energy = 0
  let rows = 0, strongRows = 0, widest = 0
  for (let y = 0, i = 0; y < PROBE_HEIGHT; y += 4) {
    let edges = 0, first = -1, last = 0
    for (let x = 0; x < PROBE_WIDTH; x++, i++) {
      const p = (y * PROBE_WIDTH + x) * 4
      const gray = (rgba[p] * 77 + rgba[p + 1] * 150 + rgba[p + 2] * 29) >> 8
      sample[i] = gray
      brightness += gray
      if (previous) motion += Math.abs(gray - previous[i])
      if (!x) continue
      const diff = Math.abs(gray - sample[i - 1])
      energy += diff
      if (diff >= 18) {
        if (first === -1) first = x
        last = x
        edges++
      }
    }
    if (edges >= 14) {
      rows++
      widest = Math.max(widest, last - first)
      if (edges >= 36) strongRows++
    }
  }
  const sharpness = Math.round(10 * energy / sample.length) / 10
  const pattern = rows >= 3
  const moving = motion / sample.length > 18
  const strong = strongRows >= 3
  let hint = "idle"
  if (brightness / sample.length < 40) hint = "dark"
  else if (moving) hint = "moving"
  else if (pattern && widest < PROBE_WIDTH * 0.45) hint = "small"
  else if (strong) hint = "reading"
  else if (pattern) hint = "focus"
  return { sample, sharpness, pattern, hint }
}

export const COACHING = {
  idle: ["Show the back of your ID inside the box", "primary"],
  dark: ["Move into better light", "warning"],
  moving: ["Hold your ID still", "warning"],
  small: ["Move closer and keep the whole barcode in view", "warning"],
  focus: ["Hold still while the camera focuses…", "primary"],
  reading: ["Reading barcode…", "primary"]
}

const wide = {
  formats: ["PDF417"], textMode: "Plain", maxNumberOfSymbols: 1,
  tryDownscale: true, tryHarder: true, tryRotate: false, tryInvert: false
}
export const thorough = { ...wide, tryRotate: true, tryInvert: true }

export function decodeStrategy(attempt) {
  return attempt % 5 === 0
    ? { name: "full", options: thorough }
    : { name: "wide", options: wide }
}

export function drawCrop(canvas, video, crop, limit) {
  const scale = Math.min(1, limit / Math.max(crop.sw, crop.sh))
  const width = Math.max(1, Math.round(crop.sw * scale))
  const height = Math.max(1, Math.round(crop.sh * scale))
  if (canvas.width !== width) canvas.width = width
  if (canvas.height !== height) canvas.height = height
  const ctx = canvas.getContext("2d", { willReadFrequently: true })
  ctx.drawImage(video, crop.sx, crop.sy, crop.sw, crop.sh, 0, 0, width, height)
  return ctx.getImageData(0, 0, width, height)
}

function birthDate(value) {
  const digits = value?.replace(/[-/]/g, "")
  if (!/^\d{8}$/.test(digits)) return ""
  const iso = /^(19|20)/.test(digits)
    ? digits
    : digits.slice(4) + digits.slice(0, 4)
  if (!/^(19|20)/.test(iso)) return ""
  const date = `${iso.slice(0, 4)}-${iso.slice(4, 6)}-${iso.slice(6)}`
  const ms = Date.parse(date)
  return Number.isFinite(ms) && new Date(ms).toISOString().startsWith(date) ? date : ""
}

function titleCase(value) {
  return value.toLowerCase().replace(/\b\w/g, c => c.toUpperCase())
}

export function parseAamva(raw) {
  const fields = {}
  const normalized = raw.replace(/<(?:LF|CR|RS|GS|FS|US)>/gi, "\n")
  for (const line of normalized.split(/[\r\n\x1c-\x1f]+/)) {
    // Only recognize subfile prefixes at a field boundary or after an
    // AAMVA header. Names like MIDDLETON and KIDDER contain "IDD".
    const field = line.trim().replace(/^(?:@?\s*(?:ANSI|AAMVA)\s*\d+.*?)?(?:DL|ID)(?=D[A-Z]{2})/, "")
    const match = field.match(/^(D[A-Z]{2})(.+)$/)
    if (match) fields[match[1]] = match[2].trim()
  }

  const [family, given] = (fields.DAA || "").split(",").map(part => part.trim())
  const first = fields.DAC || fields.DCT || given || ""
  return {
    firstname: titleCase(first.split(/[\s,]+/)[0]),
    lastname: titleCase(fields.DCS || family || ""),
    dob: birthDate(fields.DBB),
    licenseNumber: fields.DAQ || "",
    licenseState: (fields.DAJ || "").toUpperCase().slice(0, 2),
    allFields: fields
  }
}
