import { Controller } from "@hotwired/stimulus"
import { rememberPlace } from "controllers/lib/ticket_date_place"

// The month calendar on a production's ticket page at desktop width
// (tickets/date_picker/_calendar, Tim 2026-11-28). The server renders each
// month with shows and the chosen date's month showing; the arrows move
// through those months only. Days and times are links to their date's page.
export default class extends Controller {
  static targets = ["month"]

  previous() { this.move(-1) }
  next() { this.move(1) }

  remember() {
    rememberPlace(this.element)
  }

  move(direction) {
    const months = this.monthTargets
    const index = months.findIndex((month) => !month.hidden)
    const to = Math.max(0, Math.min(index + direction, months.length - 1))
    months.forEach((month, i) => { month.hidden = i !== to })
    const arrow = months[to].querySelector(direction < 0 ? "[aria-label='Previous month']" : "[aria-label='Next month']")
    if (arrow && !arrow.disabled) arrow.focus()
  }
}
