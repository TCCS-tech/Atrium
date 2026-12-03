import { Controller } from "@hotwired/stimulus"

// Displays Offenders.io registry matches in a clean, XSS-safe Bootstrap table modal.
export default class extends Controller {
  static targets = ["modal", "title", "subtitle", "tbody", "empty"]

  open(event) {
    const btn = event.currentTarget
    const title = btn.dataset.offendersTitle || "Offender Registry Records"
    const subtitle = btn.dataset.offendersSubtitle || ""
    const raw = btn.dataset.offendersPayload || "[]"

    let offenders = []
    try {
      const parsed = JSON.parse(raw)
      if (Array.isArray(parsed)) offenders = parsed
    } catch (_) {}

    if (this.hasTitleTarget) this.titleTarget.textContent = title
    if (this.hasSubtitleTarget) this.subtitleTarget.textContent = subtitle

    if (this.hasTbodyTarget) {
      this.tbodyTarget.innerHTML = ""
      if (offenders.length === 0) {
        if (this.hasEmptyTarget) this.emptyTarget.classList.remove("d-none")
      } else {
        if (this.hasEmptyTarget) this.emptyTarget.classList.add("d-none")
        offenders.forEach((offender) => {
          this.tbodyTarget.appendChild(this.buildRow(offender))
        })
      }
    }

    if (window.bootstrap?.Modal && this.hasModalTarget) {
      window.bootstrap.Modal.getOrCreateInstance(this.modalTarget).show()
    }
  }

  buildRow(o) {
    const tr = document.createElement("tr")

    // Photo cell (offenderImageUrlR2 preferred, fallback to offenderImageUrl, with links to both)
    const tdPhoto = document.createElement("td")
    const primaryImg = this.safeUrl(o.offenderImageUrlR2) || this.safeUrl(o.offenderImageUrl)
    const secondaryImg = this.safeUrl(o.offenderImageUrl)
    if (primaryImg) {
      const img = document.createElement("img")
      img.src = primaryImg
      img.alt = o.name || "Offender photo"
      img.className = "rounded border"
      img.style.cssText = "width: 64px; height: 76px; object-fit: cover;"
      if (secondaryImg && secondaryImg !== primaryImg) {
        img.onerror = () => {
          img.onerror = null
          img.src = secondaryImg
        }
      }
      tdPhoto.appendChild(img)

      const linksDiv = document.createElement("div")
      linksDiv.className = "small mt-1 d-flex flex-column"
      if (this.safeUrl(o.offenderImageUrl)) {
        linksDiv.appendChild(this.externalLink("Img", o.offenderImageUrl))
      }
      if (this.safeUrl(o.offenderImageUrlR2)) {
        linksDiv.appendChild(this.externalLink("Img R2", o.offenderImageUrlR2))
      }
      tdPhoto.appendChild(linksDiv)
    } else {
      tdPhoto.textContent = "—"
    }
    tr.appendChild(tdPhoto)

    // Name + offenderUrl link
    const tdName = document.createElement("td")
    const nameEl = document.createElement("div")
    nameEl.className = "fw-bold"
    nameEl.textContent = o.name || `${o.firstName || ""} ${o.lastName || ""}`.trim() || "—"
    tdName.appendChild(nameEl)
    if (this.safeUrl(o.offenderUrl)) {
      const linkWrap = document.createElement("div")
      linkWrap.className = "small mt-1"
      linkWrap.appendChild(this.externalLink("View Registry Record", o.offenderUrl))
      tdName.appendChild(linkWrap)
    }
    tr.appendChild(tdName)

    // DOB
    const tdDob = document.createElement("td")
    tdDob.className = "text-nowrap small"
    tdDob.textContent = this.formatDob(o.dob)
    tr.appendChild(tdDob)

    // Risk Level
    const tdRisk = document.createElement("td")
    const riskBadge = document.createElement("span")
    riskBadge.className = "badge bg-warning text-dark text-wrap text-start"
    riskBadge.textContent = o.riskLevel || "—"
    tdRisk.appendChild(riskBadge)
    tr.appendChild(tdRisk)

    // isPredator
    const tdPredator = document.createElement("td")
    const predBadge = document.createElement("span")
    if (o.isPredator === true) {
      predBadge.className = "badge bg-danger"
      predBadge.textContent = "Yes"
    } else if (o.isPredator === false) {
      predBadge.className = "badge bg-secondary"
      predBadge.textContent = "No"
    } else {
      predBadge.className = "text-muted small"
      predBadge.textContent = "—"
    }
    tdPredator.appendChild(predBadge)
    tr.appendChild(tdPredator)

    // Crime
    const tdCrime = document.createElement("td")
    tdCrime.className = "small"
    tdCrime.textContent = o.crime || "—"
    tr.appendChild(tdCrime)

    return tr
  }

  externalLink(label, url) {
    const a = document.createElement("a")
    a.href = url
    a.target = "_blank"
    a.rel = "noopener noreferrer"
    a.textContent = label
    return a
  }

  safeUrl(url) {
    if (typeof url !== "string") return null
    const trimmed = url.trim()
    return /^https?:\/\//i.test(trimmed) ? trimmed : null
  }

  formatDob(dob) {
    if (!dob) return "—"
    const match = String(dob).match(/^(\d{4}-\d{2}-\d{2})/)
    return match ? match[1] : String(dob)
  }
}
