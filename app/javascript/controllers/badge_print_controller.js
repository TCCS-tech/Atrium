import { Controller } from "@hotwired/stimulus"

// Handles Brother QL badge printing via browser print / AirPrint
export default class extends Controller {
  static values = { auto: Boolean }

  connect() {
    if (this.autoValue) {
      setTimeout(() => window.print(), 350)
    }
  }

  print() {
    window.print()
  }
}
