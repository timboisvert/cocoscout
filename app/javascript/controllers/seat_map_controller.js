import { Controller } from "@hotwired/stimulus"
import { drawChart } from "controllers/lib/seat_chart_svg"

// Draws a date's seats from a JSON payload (Ticketing::Seating#payload) and
// lets people pick them: the manager's seat map of a date, and a buyer's
// picker (only free seats of a type for sale). The chart's own workspace
// is seat_chart_editor_controller. Picking fires
// "seat-map:change" with the picked seats; a form can mirror them into
// hidden inputs (inputsTarget) and a line of text (summaryTarget).
//
// data-seat-map-mode-value: "manage" (any seat but one not for sale),
// "buy" (free seats only, and only in sections with a tier).
// data-seat-map-max-value: how many seats may be picked (buy mode).
export default class extends Controller {
  static targets = ["svg", "inputs", "summary", "count", "total", "moveFrom", "moveTo", "moveWords"]
  static values = { payload: Object, mode: { type: String, default: "manage" }, max: { type: Number, default: 0 }, name: { type: String, default: "seat_ids[]" } }

  connect() {
    this.picked = new Map()
    this.draw()
  }

  // The room is drawn by the shared picture (lib/seat_chart_svg); this says
  // how a seat looks here and what picking one does.
  draw() {
    drawChart(this.svgTarget, this.payloadValue, {
      caption: (section) => section.tier_name
        ? `${section.name} · ${section.tier_name}${section.price_cents != null ? " · $" + (section.price_cents / 100).toFixed(2) : ""}` : section.name,
      seatClass: (seat, section) => this.seatClass(seat, section),
      seatTitle: (seat, section) => this.seatTitle(seat, section),
      standingClass: (section) => `fill-pink-50 stroke-pink-300 ${this.modeValue === "buy" && section.tier_id ? "cursor-pointer" : ""}`,
      standingWords: (section) => section.standing_remaining != null
        ? `Standing · ${section.standing_remaining} of ${section.standing_capacity} left` : `Standing room for ${section.standing_capacity}`,
      onSeat: (seat, section, circle) => {
        if (!this.pickable(seat, section)) return
        circle.classList.add("cursor-pointer")
        circle.addEventListener("click", () => this.toggle(seat, section, circle))
      }
    })
  }

  seatClass(seat, section) {
    if (this.picked.has(seat.id)) return "fill-pink-600 stroke-pink-700 text-white"
    switch (seat.status) {
      case "killed": return "fill-gray-100 stroke-gray-200 text-gray-300"
      case "sold": return "fill-gray-400 stroke-gray-500 text-white"
      case "mine": return "fill-green-500 stroke-green-600 text-white"
      case "held": return "fill-amber-200 stroke-amber-400 text-amber-900"
      default:
        if (this.modeValue === "buy" && !section.tier_id) return "fill-gray-200 stroke-gray-300 text-gray-400"
        if (seat.kind === "wheelchair" || seat.kind === "companion") return "fill-sky-100 stroke-sky-400 text-sky-800"
        if (seat.kind === "restricted_view") return "fill-white stroke-gray-400 text-gray-500"
        return "fill-white stroke-gray-400 text-gray-700"
    }
  }

  seatTitle(seat, section) {
    const bits = [`${section.name} ${seat.label}`]
    if (seat.kind !== "standard") bits.push(seat.kind.replace("_", " "))
    if (seat.status === "sold") bits.push("sold")
    if (seat.status === "held") bits.push(`held: ${seat.hold?.name || ""}`)
    if (seat.status === "killed") bits.push("not for sale")
    if (seat.note) bits.push(seat.note)
    return bits.join(" · ")
  }

  pickable(seat, section) {
    if (seat.status === "killed") return false
    if (this.modeValue === "buy") return seat.status === "free" && !!section.tier_id
    return true
  }

  toggle(seat, section, circle) {
    if (this.picked.has(seat.id)) {
      this.picked.delete(seat.id)
    } else {
      if (this.maxValue > 0 && this.picked.size >= this.maxValue) {
        if (this.maxValue === 1) this.picked.clear(); else return this.flash(`Up to ${this.maxValue} seats.`)
      }
      this.picked.set(seat.id, { seat, section })
    }
    this.draw()
    this.sync()
  }

  clear() {
    this.picked.clear()
    this.draw()
    this.sync()
  }

  sync() {
    const list = [...this.picked.values()]
    if (this.hasInputsTarget) {
      this.inputsTarget.innerHTML = list.map(({ seat }) => `<input type="hidden" name="${this.nameValue}" value="${seat.id}">`).join("")
    }
    if (this.hasSummaryTarget) {
      this.summaryTarget.textContent = list.length ? list.map(({ seat, section }) => `${section.name} ${seat.label}`).join(", ") : ""
    }
    if (this.hasCountTarget) this.countTarget.textContent = list.length
    if (this.hasTotalTarget) {
      const cents = list.reduce((sum, { section }) => sum + (section.price_cents || 0), 0)
      this.totalTarget.textContent = list.length ? `$${(cents / 100).toFixed(2)}` : ""
    }
    // Moving a ticket: one sold seat and one free seat picked together.
    if (this.hasMoveFromTarget) {
      const sold = list.find(({ seat }) => seat.status === "sold")
      const free = list.find(({ seat }) => seat.status === "free")
      this.moveFromTarget.value = sold ? sold.seat.ticket_id : ""
      this.moveToTarget.value = free ? free.seat.id : ""
      if (this.hasMoveWordsTarget) {
        this.moveWordsTarget.textContent = sold && free ? `${sold.section.name} ${sold.seat.label} → ${free.section.name} ${free.seat.label}`
          : sold ? "Now tap the free seat to move them to." : "Tap a sold seat, then a free one."
      }
    }
    this.dispatch("change", { detail: { seats: list.map(({ seat, section }) => ({ id: seat.id, label: seat.label, section_id: section.id, tier_id: section.tier_id })) } })
  }

  flash(message) {
    if (this.hasSummaryTarget) this.summaryTarget.textContent = message
  }
}
