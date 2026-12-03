import { Controller } from "@hotwired/stimulus"

// Persists the selected kiosk sign-in location (elementary, secondary, gate) in localStorage
// and syncs it to hidden form inputs so it survives page reloads on the tablet.
export default class extends Controller {
  static targets = ["select", "input"]

  static STORAGE_KEY = "atrium_kiosk_location"
  static VALID_LOCATIONS = ["elementary", "secondary", "gate"]

  connect() {
    let saved = null
    try {
      saved = window.localStorage.getItem(this.constructor.STORAGE_KEY)
    } catch (_) {}

    const current = this.constructor.VALID_LOCATIONS.includes(saved) ? saved : "elementary"
    this.apply(current)
  }

  change(event) {
    const value = event.target.value
    if (!this.constructor.VALID_LOCATIONS.includes(value)) return

    try {
      window.localStorage.setItem(this.constructor.STORAGE_KEY, value)
    } catch (_) {}

    this.apply(value)
  }

  apply(value) {
    this.selectTargets.forEach((el) => {
      el.value = value
    })
    this.inputTargets.forEach((el) => {
      el.value = value
    })
  }
}
