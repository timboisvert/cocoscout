import { Controller } from "@hotwired/stimulus"

// The ticket page shows the chosen date's tile or the date rail, never both
// (tickets/_date_picker, Tim 2026-11-30). "Select a different show" on the
// tile puts the rail in its place; "Keep <date>" on the rail puts the tile
// back. Choosing a time on the rail is a link to that date's page, which
// arrives showing the tile.
export default class extends Controller {
  static targets = ["rail", "tile", "opener"]

  open() {
    this.show(true)
    this.railTarget.querySelector("[data-chosen] a, a[data-chosen], [aria-current='page']")?.focus({ preventScroll: true })
  }

  keep() {
    this.show(false)
    if (this.hasOpenerTarget) this.openerTarget.focus({ preventScroll: true })
  }

  show(rail) {
    this.railTarget.hidden = !rail
    this.tileTarget.hidden = rail
    if (this.hasOpenerTarget) this.openerTarget.setAttribute("aria-expanded", String(rail))
  }
}
