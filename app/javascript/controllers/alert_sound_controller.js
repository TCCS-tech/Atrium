import { Controller } from "@hotwired/stimulus"

// Plays an audible security alert using the Web Audio API when a visitor is flagged.
export default class extends Controller {
  connect() {
    this.muted = false
    this.playTone()
    this.interval = setInterval(() => {
      if (!this.muted) this.playTone()
    }, 4500)
  }

  disconnect() {
    if (this.interval) clearInterval(this.interval)
    if (this.audioCtx) {
      try { this.audioCtx.close() } catch (_) {}
    }
  }

  toggleMute(event) {
    this.muted = !this.muted
    event.currentTarget.textContent = this.muted ? "Unmute Alert Sound" : "Mute Alert Sound"
  }

  playTone() {
    try {
      const AudioContext = window.AudioContext || window.webkitAudioContext
      if (!AudioContext) return
      this.audioCtx = this.audioCtx || new AudioContext()
      const now = this.audioCtx.currentTime

      // Two-tone attention alert
      ;[880, 660, 880].forEach((freq, idx) => {
        const osc = this.audioCtx.createOscillator()
        const gain = this.audioCtx.createGain()
        osc.type = "triangle"
        osc.frequency.setValueAtTime(freq, now + idx * 0.22)
        gain.gain.setValueAtTime(0.25, now + idx * 0.22)
        gain.gain.exponentialRampToValueAtTime(0.001, now + idx * 0.22 + 0.2)
        osc.connect(gain)
        gain.connect(this.audioCtx.destination)
        osc.start(now + idx * 0.22)
        osc.stop(now + idx * 0.22 + 0.21)
      })
    } catch (_) {}
  }
}
