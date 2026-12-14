import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "logBox",
    "importButton",
    "statusBadge",
    "progressSummary",
    "activeCount",
    "relationsCount",
    "archivedCount",
    "lastSynced",
    "errorAlert"
  ]

  static values = {
    statusUrl: String,
    importUrl: String,
    running: { type: Boolean, default: false },
    interval: { type: Number, default: 1000 }
  }

  connect() {
    this.scrollLogsToBottom()
    if (this.runningValue) {
      this.startPolling()
    }
  }

  disconnect() {
    this.stopPolling()
  }

  async startImport(event) {
    event.preventDefault()
    if (!this.hasImportUrlValue) return

    this.hideError()
    this.setButtonRunning(true)

    const token = document.querySelector('meta[name="csrf-token"]')?.content
    try {
      const response = await fetch(this.importUrlValue, {
        method: "POST",
        headers: {
          "Accept": "application/json",
          "X-CSRF-Token": token || ""
        },
        credentials: "same-origin"
      })

      const data = await response.json()
      if (!response.ok) {
        this.showError(data.error || `Failed to start import (${response.status})`)
        this.setButtonRunning(false)
        return
      }

      this.applyStatus(data)
      this.startPolling()
    } catch (error) {
      this.showError(`Network error starting import: ${error.message}`)
      this.setButtonRunning(false)
    }
  }

  startPolling() {
    this.stopPolling()
    this.timer = setInterval(() => this.poll(), this.intervalValue)
  }

  stopPolling() {
    if (this.timer) {
      clearInterval(this.timer)
      this.timer = null
    }
  }

  async poll() {
    if (!this.hasStatusUrlValue) return

    try {
      const response = await fetch(this.statusUrlValue, {
        headers: { "Accept": "application/json" },
        credentials: "same-origin",
        cache: "no-store"
      })
      if (!response.ok) return

      const data = await response.json()
      this.applyStatus(data)

      if (!data.running) {
        this.stopPolling()
      }
    } catch (_) {}
  }

  applyStatus(data) {
    if (this.hasLogBoxTarget && Array.isArray(data.logs)) {
      this.logBoxTarget.value = data.logs.join("\n")
      this.scrollLogsToBottom()
    }

    if (this.hasActiveCountTarget && typeof data.students_active === "number") {
      this.activeCountTarget.textContent = data.students_active.toLocaleString()
    }

    if (this.hasRelationsCountTarget && typeof data.relations_count === "number") {
      this.relationsCountTarget.textContent = data.relations_count.toLocaleString()
    }

    if (this.hasArchivedCountTarget && typeof data.students_archived === "number") {
      this.archivedCountTarget.textContent = data.students_archived.toLocaleString()
    }

    if (this.hasLastSyncedTarget && data.last_synced_at) {
      this.lastSyncedTarget.textContent = data.last_synced_at
    }

    if (this.hasStatusBadgeTarget) {
      this.updateStatusBadge(data.running ? "running" : data.status)
    }

    if (this.hasProgressSummaryTarget) {
      const parts = []
      if (data.pages_processed > 0) parts.push(`Pages: ${data.pages_processed}`)
      if (data.upserted_count > 0) parts.push(`Students: ${data.upserted_count}`)
      if (data.relations_upserted_count > 0) parts.push(`Relations: ${data.relations_upserted_count}`)
      if (data.archived_count > 0) parts.push(`Archived: ${data.archived_count}`)
      this.progressSummaryTarget.textContent = parts.join(" · ")
    }

    if (data.status === "failed" && data.error) {
      this.showError(data.error)
    } else {
      this.hideError()
    }

    this.setButtonRunning(Boolean(data.running))
  }

  updateStatusBadge(status) {
    const badge = this.statusBadgeTarget
    badge.className = "badge"

    switch (status) {
      case "running":
        badge.classList.add("bg-primary")
        badge.textContent = "Running..."
        break
      case "completed":
        badge.classList.add("bg-success")
        badge.textContent = "Completed"
        break
      case "failed":
        badge.classList.add("bg-danger")
        badge.textContent = "Failed"
        break
      default:
        badge.classList.add("bg-secondary")
        badge.textContent = "Idle"
    }
  }

  setButtonRunning(running) {
    if (!this.hasImportButtonTarget) return
    const btn = this.importButtonTarget
    btn.disabled = running
    btn.textContent = running ? "Importing..." : "Import Students Now"
  }

  showError(message) {
    if (!this.hasErrorAlertTarget) return
    this.errorAlertTarget.textContent = message
    this.errorAlertTarget.classList.remove("d-none")
  }

  hideError() {
    if (!this.hasErrorAlertTarget) return
    this.errorAlertTarget.textContent = ""
    this.errorAlertTarget.classList.add("d-none")
  }

  scrollLogsToBottom() {
    if (!this.hasLogBoxTarget) return
    this.logBoxTarget.scrollTop = this.logBoxTarget.scrollHeight
  }
}
