import { Controller } from "@hotwired/stimulus"
import { rememberPlace, readPlace } from "controllers/lib/ticket_date_place"

// The date rail on ticket pages and the ticket card (tickets/date_picker/_rail,
// Tim 2026-11-28): month tabs over a sideways row of day tiles. Narrow spaces
// show 3 month tabs, wider ones 5, with arrows to page through the rest; the
// labels are never shortened ("1 show", "4 shows"). The "Only:" chips keep one
// weekday's tiles and recount each month. The row of days has no scrollbar: a
// round arrow over its left or right edge moves it while there are more days
// that way (Tim, 2026-11-30). The times are links to their date's
// page; the server marks the chosen one.
export default class extends Controller {
  static targets = ["tab", "earlier", "later", "rail", "tile", "count", "filter", "note", "fade", "fadeBack", "back", "forward", "empty"]
  static values = { month: String }

  connect() {
    this.month = this.monthValue
    this.weekday = null
    this.start = null
    const place = readPlace()
    const back = place && place.rail && place.month === this.month ? place : null
    if (back && back.weekday != null) this.applyWeekday(String(back.weekday))
    this.observer = new ResizeObserver(() => this.layout())
    this.observer.observe(this.element)
    this.layout()
    const rail = this.currentRail
    if (back && rail && rail.clientWidth) {
      rail.scrollLeft = back.railScroll || 0
      this.revealed = true
    }
    this.hints()
  }

  disconnect() {
    this.observer?.disconnect()
  }

  choose(event) {
    this.month = event.currentTarget.dataset.month
    this.layout()
    if (this.currentRail) this.currentRail.scrollLeft = 0
    this.hints()
  }

  earlier() { this.page(-1) }
  later() { this.page(1) }

  filter(event) {
    const wday = event.currentTarget.dataset.wday
    this.applyWeekday(this.weekday === wday ? null : wday)
    this.layout()
    if (this.currentRail) this.currentRail.scrollLeft = 0
    this.hints()
  }

  // The arrows over the row of days: most of a row at a time.
  back() { this.slide(-1) }
  forward() { this.slide(1) }

  // Before a time's link loads its page: where to put things back.
  remember() {
    rememberPlace(this.element, { rail: true, month: this.month, weekday: this.weekday, railScroll: this.currentRail?.scrollLeft || 0 })
  }

  // Swipe for N more, and the fade at the right edge while there's more.
  hints() {
    const rail = this.currentRail
    if (!rail || !rail.clientWidth) return
    const tiles = this.visibleTiles(rail)
    const tab = this.tabTargets.find((t) => t.dataset.month === this.month)
    const width = tiles[0] ? tiles[0].getBoundingClientRect().width + 8 : 1
    const more = tiles.length - Math.floor((rail.clientWidth + 8) / width)
    this.noteTarget.hidden = more <= 0
    if (more > 0) this.noteTarget.textContent = `Swipe for ${more} more in ${tab?.dataset.monthName || "this month"}`
    const atEnd = rail.scrollLeft + rail.clientWidth >= rail.scrollWidth - 4
    const atStart = rail.scrollLeft <= 4
    this.fadeTarget.hidden = atEnd
    this.forwardTarget.hidden = atEnd
    this.fadeBackTarget.hidden = atStart
    this.backTarget.hidden = atStart
    this.emptyTargets.forEach((empty) => {
      const mine = empty.parentElement === rail
      empty.hidden = !(mine && tiles.length === 0 && this.weekday != null)
      if (mine && !empty.hidden) {
        const day = this.filterTargets.find((f) => f.dataset.wday === this.weekday)?.textContent.trim()
        empty.textContent = `No ${day ? `shows on ${this.weekdayName(day)}` : "shows"} in ${tab?.dataset.monthName || "this month"}.`
      }
    })
  }

  // private

  slide(direction) {
    const rail = this.currentRail
    if (!rail) return
    const tile = this.visibleTiles(rail)[0]
    const step = Math.max(rail.clientWidth - (tile ? tile.getBoundingClientRect().width + 8 : 0), 80)
    rail.scrollBy({ left: direction * step, behavior: "smooth" })
  }

  get currentRail() {
    return this.railTargets.find((rail) => rail.dataset.month === this.month)
  }

  get months() {
    return this.tabTargets.map((tab) => tab.dataset.month)
  }

  get perPage() {
    return this.element.clientWidth < 480 ? 3 : 5
  }

  page(direction) {
    const per = this.perPage
    this.start = Math.max(0, Math.min((this.start || 0) + direction * per, this.months.length - per))
    this.month = this.months[this.start]
    this.layout()
    if (this.currentRail) this.currentRail.scrollLeft = 0
    this.hints()
  }

  layout() {
    const months = this.months
    if (!this.element.clientWidth) {
      // Not laid out yet (no width): just keep the right month showing.
      this.railTargets.forEach((rail) => { rail.hidden = rail.dataset.month !== this.month })
      return
    }
    const per = this.perPage
    const paged = months.length > per
    const index = Math.max(0, months.indexOf(this.month))
    if (this.start == null || index < this.start || index >= this.start + per) {
      this.start = Math.max(0, Math.min(index, months.length - per))
    }
    this.tabTargets.forEach((tab, i) => {
      tab.hidden = paged && (i < this.start || i >= this.start + per)
      tab.classList.toggle("flex-1", paged)
      tab.classList.toggle("flex-none", !paged)
      tab.setAttribute("aria-pressed", String(tab.dataset.month === this.month))
    })
    this.earlierTarget.hidden = !paged
    this.laterTarget.hidden = !paged
    this.earlierTarget.disabled = this.start === 0
    this.laterTarget.disabled = this.start + per >= months.length
    this.railTargets.forEach((rail) => { rail.hidden = rail.dataset.month !== this.month })
    // The first time the rail has a width: bring the chosen day into view.
    if (!this.revealed) {
      this.revealed = true
      this.revealChosen()
    }
    this.hints()
  }

  applyWeekday(wday) {
    this.weekday = wday
    this.filterTargets.forEach((f) => f.setAttribute("aria-pressed", String(f.dataset.wday === wday)))
    this.tileTargets.forEach((tile) => { tile.hidden = wday != null && tile.dataset.wday !== wday })
    this.railTargets.forEach((rail) => {
      const shows = this.visibleTiles(rail).reduce((sum, tile) => sum + Number(tile.dataset.slots), 0)
      const tab = this.tabTargets.find((t) => t.dataset.month === rail.dataset.month)
      const count = tab && this.countTargets.find((c) => tab.contains(c))
      if (count) count.textContent = `${shows} ${shows === 1 ? "show" : "shows"}`
    })
  }

  visibleTiles(rail) {
    return this.tileTargets.filter((tile) => rail.contains(tile) && !tile.hidden)
  }

  // "Sats" on the chip, "Saturdays" in a sentence.
  weekdayName(chip) {
    const names = { Suns: "Sundays", Mons: "Mondays", Tues: "Tuesdays", Weds: "Wednesdays", Thurs: "Thursdays", Fris: "Fridays", Sats: "Saturdays" }
    return names[chip] || chip
  }

  revealChosen() {
    const rail = this.currentRail
    const tile = rail && this.tileTargets.find((t) => rail.contains(t) && t.hasAttribute("data-chosen"))
    if (!tile || !rail.clientWidth) return
    if (tile.offsetLeft + tile.offsetWidth > rail.scrollLeft + rail.clientWidth) rail.scrollLeft = tile.offsetLeft - 44 // clear of the arrow over the left edge
  }
}
