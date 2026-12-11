// Keep the fine detail for focus and average 5x5 blocks for motion and card edges.
export const FRAME_WIDTH = 320
export const FRAME_HEIGHT = 200
const WIDTH = 64
const HEIGHT = 40
const MIN_INTERVAL_MS = 750
const RECHECK_MS = 1500
const IDLE_RECHECK_MS = 4000

export function analyzeFrame(rgba) {
  const gray = new Uint8Array(FRAME_WIDTH * FRAME_HEIGHT)
  const sums = new Uint16Array(WIDTH * HEIGHT)
  let total = 0
  for (let y = 0, i = 0; y < FRAME_HEIGHT; y++) {
    const row = Math.floor(y / 5) * WIDTH
    for (let x = 0; x < FRAME_WIDTH; x++, i++) {
      const p = i * 4
      gray[i] = (rgba[p] * 77 + rgba[p + 1] * 150 + rgba[p + 2] * 29) >> 8
      sums[row + Math.floor(x / 5)] += gray[i]
      total += gray[i]
    }
  }

  const sample = Uint8Array.from(sums, sum => Math.round(sum / 25))
  return {
    sample,
    brightness: total / gray.length,
    sharpness: laplacianVariance(gray),
    card: hasCardEdges(sample)
  }
}

function laplacianVariance(gray) {
  let sum = 0
  let squares = 0
  for (let y = 1; y < FRAME_HEIGHT - 1; y++) {
    for (let x = 1; x < FRAME_WIDTH - 1; x++) {
      const i = y * FRAME_WIDTH + x
      const value = gray[i - 1] + gray[i + 1] + gray[i - FRAME_WIDTH] + gray[i + FRAME_WIDTH] - 4 * gray[i]
      sum += value
      squares += value * value
    }
  }
  const count = (FRAME_WIDTH - 2) * (FRAME_HEIGHT - 2)
  return squares / count - (sum / count) ** 2
}

// Look for long, consistently signed edges on opposite sides of the guide.
// Several slopes allow hand-held tilt. Require only three sides so a hand can
// cover one edge. Gemini checks whether the entire ID is in frame.
function edgePosition(sample, vertical, far) {
  const across = vertical ? WIDTH : HEIGHT
  const along = vertical ? HEIGHT : WIDTH
  const stride = vertical ? 1 : WIDTH
  const radius = Math.floor(along * 0.23)
  let best = null
  let bestVotes = radius // more than half the sampled edge
  for (let d = 1; d <= across * 0.32; d++) {
    const center = far ? across - 1 - d : d
    for (const slope of [-0.25, -0.125, 0, 0.125, 0.25]) {
      let votes = 0
      for (let k = -radius; k <= radius; k++) {
        const pos = center + Math.round(slope * k)
        if (pos < 1 || pos >= across - 1) continue
        const t = along / 2 + k
        const i = vertical ? t * WIDTH + pos : pos * WIDTH + t
        const diff = sample[i + stride] - sample[i - stride]
        if (Math.abs(diff) >= 16) votes += Math.sign(diff)
      }
      if (Math.abs(votes) > bestVotes) {
        bestVotes = Math.abs(votes)
        best = center
      }
    }
  }
  return best
}

function hasCardEdges(sample) {
  const left = edgePosition(sample, true, false)
  const right = edgePosition(sample, true, true)
  if (left === null && right === null) return false
  const top = edgePosition(sample, false, false)
  const bottom = edgePosition(sample, false, true)
  const missing = [left, right, top, bottom].filter(edge => edge === null).length
  if (missing > 1) return false
  if (missing === 1) return true
  const ratio = (right - left) / (bottom - top)
  return ratio >= 1.1 && ratio <= 2.2
}

export function meanAbsDiff(a, b) {
  if (!b) return Infinity
  let sum = 0
  for (let i = 0; i < a.length; i++) sum += Math.abs(a[i] - b[i])
  return sum / a.length
}

export function evaluationDue(elapsed, sceneDiff, idle) {
  if (elapsed < MIN_INTERVAL_MS) return false
  return idle
    ? sceneDiff >= 6 || elapsed >= IDLE_RECHECK_MS
    : sceneDiff >= 2.5 || elapsed >= RECHECK_MS
}

// Translate a centered object-fit: cover preview into native camera pixels.
// Pass the margin as a fraction of the guide on each side.
export function guideCropRect(video, guide, padding) {
  const { videoWidth: vw, videoHeight: vh } = video
  const view = video.getBoundingClientRect()
  const box = guide.getBoundingClientRect()
  if (!vw || !vh || !view.width || !view.height || !box.width || !box.height) return null

  const scale = Math.max(view.width / vw, view.height / vh)
  const offsetX = (vw * scale - view.width) / 2
  const offsetY = (vh * scale - view.height) / 2
  const left = box.left - view.left + offsetX
  const top = box.top - view.top + offsetY
  const sx = Math.max(0, Math.round((left - box.width * padding) / scale))
  const sy = Math.max(0, Math.round((top - box.height * padding) / scale))
  const right = Math.min(vw, Math.round((left + box.width * (1 + padding)) / scale))
  const bottom = Math.min(vh, Math.round((top + box.height * (1 + padding)) / scale))
  if (right <= sx || bottom <= sy) return null
  return { sx, sy, sw: right - sx, sh: bottom - sy }
}
