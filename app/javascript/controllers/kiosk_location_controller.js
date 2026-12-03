import { Controller } from "@hotwired/stimulus"

// Persists the selected kiosk sign-in location (elementary, secondary, gate) in localStorage
// and syncs it to hidden form inputs. A URL-supplied initial location (?location=gate)
// overrides localStorage and updates it for the session.
export default class extends Controller {
  static targets = ["select", "input"]
  static values = { initial: String }

  static STORAGE_KEY = "atrium_kiosk_location"
  static VALID_LOCATIONS = ["elementary", "secondary", "gate"]

  connect() {
    const initial = this.hasInitialValue ? this.initialValue.trim().toLowerCase() : ""
    let current = null

    if (this.constructor.VALID_LOCATIONS.includes(initial)) {
      current = initial
      try {
        window.localStorage.setItem(this.constructor.STORAGE_KEY, current)
      } catch (_) {}
    } else {
      let saved = null
      try {
        saved = window.localStorage.getItem(this.constructor.STORAGE_KEY)
      } catch (_) {}
      current = this.constructor.VALID_LOCATIONS.includes(saved) ? saved : "elementary"
    }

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
