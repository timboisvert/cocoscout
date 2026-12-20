import { Controller } from "@hotwired/stimulus"

// Add sessions (1.5.3): says what will be made before it is, and the button
// says how many.
export default class extends Controller {
  static targets = ["starts", "ends", "hours", "byHours", "preview", "submit"]

  connect() { this.update() }

  minutes(value) {
    const [h, m] = (value || "").split(":").map(Number)
    return Number.isFinite(h) ? h * 60 + (m || 0) : null
  }

  words(total) {
    const h = Math.floor(total / 60) % 24, m = total % 60
    const hour = ((h + 11) % 12) + 1
    return `${hour}:${String(m).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`
  }

  update() {
    const from = this.minutes(this.startsTarget.value), to = this.minutes(this.endsTarget.value)
    const submit = document.querySelector("[data-add-sessions-target='submit']") || (this.hasSubmitTarget ? this.submitTarget : null)
    if (from === null || to === null || to <= from) {
      this.previewTarget.textContent = "Choose a start before the end."
      return
    }
    const length = this.byHoursTarget.checked ? Math.round(parseFloat(this.hoursTarget.value) * 60) : 0
    const times = []
    if (length > 0) { for (let t = from; t < to && times.length < 48; t += length) times.push([t, Math.min(t + length, to)]) }
    else times.push([from, to])
    const list = times.map(([a, b]) => `${this.words(a)} to ${this.words(b)}`)
    const joined = list.length > 2 ? `${list.slice(0, -1).join(", ")}, and ${list.at(-1)}` : list.join(" and ")
    this.previewTarget.textContent = `Makes ${times.length} ${times.length === 1 ? "session" : "sessions"}: ${joined}.`
    const label = submit?.querySelector("span") || submit
    if (label) label.textContent = `Add ${times.length} ${times.length === 1 ? "session" : "sessions"}`
  }
}
