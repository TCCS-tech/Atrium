import { Controller } from "@hotwired/stimulus"

// Prompts for confirmation before changing an existing kiosk QR access code.
export default class extends Controller {
  static values = { current: String }
  static targets = [ "input" ]

  confirm(event) {
    const previousCode = (this.currentValue || "").trim()
    const nextCode = (this.inputTarget.value || "").trim()

    if (!previousCode || previousCode === nextCode) return

    const message = nextCode
      ? "Changing the kiosk access code will invalidate all old QR codes. Are you sure you want to save the new code?"
      : "Clearing the kiosk access code will disable self-serve kiosk access and invalidate all old QR codes. Are you sure?"

    if (!window.confirm(message)) {
      event.preventDefault()
    }
  }
}
