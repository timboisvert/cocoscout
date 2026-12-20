import { Controller } from "@hotwired/stimulus"
import { drawChart } from "controllers/lib/seat_chart_svg"

// "F 7 and F 8", "F 7, F 8, and F 9"
const sentence = (list) => list.length < 3 ? list.join(" and ") : `${list.slice(0, -1).join(", ")}, and ${list[list.length - 1]}`
const money = (cents) => `$${(cents / 100).toFixed(2)}`

// A date's seat map for the box office (manage/ticket_seat_maps/show): one
// picture, three ways to look at it, and what a tap does.
//
// - An open seat is picked (again to let it go). While any are picked the
//   dark bar shows: what they are and what they come to, and Hold, Issue
//   comps, Sell at the box office, and Clear. Each of the three opens a
//   window whose form carries the picked seats ("seats" targets).
// - A sold seat opens its order beside the map. Move lights up the seats
//   the party can go to; tapping as many as the party has tickets fills the
//   move form (ticket_ids[] and seat_ids[], paired in order).
// - A held seat marks its hold in the list beside the map.
//
// Views: "everything" (for sale, sold, held, a group, access, picked),
// "zones" (each seat the color of its price), "subscribers" (their seats
// and the seats held for them).
export default class extends Controller {
  static targets = ["svg", "legend", "bar", "barCount", "barWords", "seats", "windowWords",
                    "order", "orderSeat", "orderSold", "orderName", "orderParty", "orderButtons", "orderLink", "refund", "refundLink",
                    "moveBox", "moveInputs", "moveWords", "moveButton", "hold"]
  static values = { payload: Object }

  connect() {
    this.picked = new Map()      // open seats picked: id => { seat, section }
    this.moveTo = new Map()      // seats a party is moving to, in the order tapped
    this.orderId = null
    this.tapped = null           // the sold seat that opened the order
    this.moving = false
    this.holdId = null
    this.view = "everything"
    this.tiers = new Map((this.payloadValue.tiers || []).map((tier) => [ tier.id, tier ]))
    this.orders = this.payloadValue.orders || {}
    this.subscriberHolds = new Set(this.payloadValue.subscriber_hold_ids || [])
    this.draw()
    this.sync()
  }

  // ---- The picture ----

  draw() {
    drawChart(this.svgTarget, this.payloadValue, {
      caption: (section) => section.name,
      seatClass: (seat, section) => this.seatClass(seat, section),
      seatStyle: (seat, section) => this.seatStyle(seat, section),
      seatTitle: (seat, section) => this.seatTitle(seat, section),
      standingClass: () => "fill-gray-50 stroke-gray-300",
      standingWords: (section) => section.standing_remaining != null
        ? `Standing · ${section.standing_remaining} of ${section.standing_capacity} left` : `Standing room for ${section.standing_capacity}`,
      onSeat: (seat, section, circle) => {
        if (seat.status === "killed") return
        circle.classList.add("cursor-pointer")
        circle.addEventListener("click", () => this.tap(seat, section))
      }
    })
  }

  tierId(seat, section) { return seat.tier_id ?? section.tier_id ?? null }
  order(seat) { return seat.order_id ? this.orders[seat.order_id] : null }
  subscriber(seat) { return seat.status === "sold" ? !!this.order(seat)?.subscriber : seat.status === "held" && this.subscriberHolds.has(seat.hold?.id) }

  // The seats a moving party can go to: open, and in the zone the tapped
  // seat is in.
  lit(seat, section) {
    return this.moving && seat.status === "free" && this.tapped && this.tierId(seat, section) === this.tierId(this.tapped.seat, this.tapped.section)
  }

  seatClass(seat, section) {
    if (seat.status === "killed") return "fill-gray-100 stroke-gray-200 text-gray-300"
    if (this.picked.has(seat.id) || this.moveTo.has(seat.id)) return "fill-pink-600 stroke-pink-700 text-white"
    if (this.moving) {
      if (this.order(seat) && seat.order_id === this.orderId) return "fill-gray-700 stroke-gray-900 text-white"
      return this.lit(seat, section) ? "fill-white stroke-pink-500 text-pink-700" : "fill-gray-100 stroke-gray-200 text-gray-300"
    }
    if (this.orderId && seat.order_id === this.orderId) return "fill-gray-700 stroke-gray-900 text-white"
    if (this.holdId && seat.hold?.id === this.holdId) return "fill-amber-400 stroke-amber-600 text-amber-950"
    if (this.view === "zones") return seat.status === "free" ? "text-white" : "text-white opacity-30"
    if (this.view === "subscribers") {
      if (!this.subscriber(seat)) return "fill-gray-100 stroke-gray-300 text-gray-400"
      return seat.status === "sold" ? "fill-indigo-500 stroke-indigo-600 text-white" : "fill-indigo-200 stroke-indigo-400 text-indigo-900"
    }
    switch (seat.status) {
      case "sold": return "fill-gray-400 stroke-gray-500 text-white"
      case "held": return seat.hold?.kind === "group" ? "fill-violet-400 stroke-violet-500 text-white" : "fill-amber-300 stroke-amber-400 text-amber-900"
      // An empty seat at a party's table: closed to buyers for this date.
      case "closed": return "fill-gray-200 stroke-gray-400 text-gray-500"
      default: return seat.kept ? "fill-sky-200 stroke-sky-400 text-sky-800" : "fill-white stroke-gray-400 text-gray-700"
    }
  }

  seatStyle(seat, section) {
    if (this.view !== "zones" || this.moving || seat.status === "killed" || this.picked.has(seat.id)) return null
    if ((this.orderId && seat.order_id === this.orderId) || (this.holdId && seat.hold?.id === this.holdId)) return null
    const color = this.tiers.get(this.tierId(seat, section))?.color
    return color ? `fill: ${color}; stroke: ${color}` : null
  }

  seatTitle(seat, section) {
    const bits = [ `${section.name} ${seat.label}` ]
    const tier = this.tiers.get(this.tierId(seat, section))
    if (tier) bits.push(tier.pwyc ? tier.name : `${tier.name} ${money(tier.price_cents)}`)
    if (seat.kind !== "standard") bits.push(seat.kind.replace("_", " "))
    if (seat.status === "sold") bits.push(`sold to ${this.order(seat)?.name || "someone"}`)
    if (seat.status === "held") bits.push(`held: ${seat.hold?.name || ""}`)
    if (seat.status === "killed") bits.push("not for sale")
    if (seat.status === "closed") bits.push("closed: an empty seat at a party's table")
    if (seat.kept) bits.push("kept for access")
    if (seat.note) bits.push(seat.note)
    return bits.join(" · ")
  }

  // An option of the "Show" dropdown (shared/filters/dropdown_filter): the
  // map changes in place, the button takes the chosen words, the menu closes.
  setView(event) {
    event.preventDefault()
    const option = event.currentTarget
    this.view = option.dataset.view
    const dropdown = option.closest("[data-controller~='dropdown']")
    const label = dropdown?.querySelector("[data-dropdown-filter-label]")
    if (label) label.textContent = option.textContent.trim()
    dropdown?.querySelector("[data-dropdown-target='menu']")?.classList.add("hidden")
    this.legendTargets.forEach((legend) => { legend.hidden = legend.dataset.view !== this.view })
    this.draw()
  }

  // ---- Taps ----

  tap(seat, section) {
    if (this.moving) return this.tapMove(seat, section)
    if (seat.status === "sold") return this.openOrder(seat, section)
    if (seat.status === "held") {
      this.picked.clear()
      this.orderId = null
      this.holdId = this.holdId === seat.hold?.id ? null : seat.hold?.id
    } else {
      this.orderId = null
      this.holdId = null
      // A tap on an open table that goes to one party picks the whole
      // table; a tap on one of its picked seats lets that seat go.
      const table = this.openTable(seat, section)
      if (table) table.forEach((other) => this.picked.set(other.id, { seat: other, section }))
      else this.picked.has(seat.id) ? this.picked.delete(seat.id) : this.picked.set(seat.id, { seat, section })
    }
    this.draw()
    this.sync()
  }

  // What the picked seats cost at full price: each seat its price, and a
  // whole-price table its one price for the people picked at it.
  totalCents(list) {
    let cents = 0
    const parties = new Map()
    for (const { seat, section } of list) {
      const tier = this.tiers.get(this.tierId(seat, section))
      if (section.kind === "tables" && section.table_sale === "table") {
        const key = `${section.id}:${seat.row}`
        if (!parties.has(key)) parties.set(key, { tier, people: 0 })
        parties.get(key).people += 1
      } else {
        cents += tier?.price_cents || 0
      }
    }
    for (const { tier, people } of parties.values()) cents += tier?.table_totals?.[people] ?? tier?.price_cents ?? 0
    return cents
  }

  // The seats of a party table nobody has, when none of them is picked yet.
  openTable(seat, section) {
    if (section.kind !== "tables" || !(section.table_sale === "party" || section.table_sale === "table")) return null
    const seats = (section.seats || []).filter((other) => other.row === seat.row && other.status !== "killed")
    return seats.every((other) => other.status === "free" && !this.picked.has(other.id)) ? seats : null
  }

  // "Pick" on an open table in the list beside the room.
  pickTable(event) {
    const ids = new Set(event.currentTarget.dataset.seats.split(",").map(Number))
    this.orderId = null
    this.holdId = null
    for (const section of this.payloadValue.sections || []) {
      for (const seat of section.seats || []) if (ids.has(seat.id) && seat.status === "free") this.picked.set(seat.id, { seat, section })
    }
    this.draw()
    this.sync()
    if (this.hasBarTarget) this.barTarget.scrollIntoView({ block: "nearest" })
  }

  clear() {
    this.picked.clear()
    this.draw()
    this.sync()
  }

  // ---- The order behind a sold seat ----

  openOrder(seat, section) {
    if (!this.order(seat)) return
    this.picked.clear()
    this.holdId = null
    this.orderId = seat.order_id
    this.tapped = { seat, section }
    this.draw()
    this.sync()
  }

  closeOrder() {
    this.orderId = null
    this.tapped = null
    this.moving = false
    this.moveTo.clear()
    this.draw()
    this.sync()
  }

  // The tickets that can move: the party's seats in the tapped seat's zone,
  // in seat order.
  movers() {
    const order = this.orders[this.orderId]
    if (!order || !this.tapped) return []
    const zone = this.tierId(this.tapped.seat, this.tapped.section)
    const seats = this.places()
    return order.tickets.filter((ticket) => { const at = seats.get(ticket.seat_id); return at && this.tierId(at.seat, at.section) === zone })
  }

  // seat id => { seat, section, index } across the whole picture, in order.
  places() {
    const seats = new Map()
    let index = 0
    for (const section of this.payloadValue.sections || []) for (const seat of section.seats || []) seats.set(seat.id, { seat, section, index: index++ })
    return seats
  }

  // Who goes where: as many of the party as seats were tapped (the tapped
  // seat and the ones nearest it first), each side in seat order, so a
  // party keeps its order in its new row.
  pairs() {
    const movers = this.movers()
    const places = this.places()
    const to = [ ...this.moveTo.values() ].sort((a, b) => places.get(a.seat.id).index - places.get(b.seat.id).index)
    const from = movers.findIndex((ticket) => ticket.seat_id === this.tapped.seat.id)
    const going = movers.map((ticket, index) => ({ ticket, index })).sort((a, b) => Math.abs(a.index - from) - Math.abs(b.index - from))
      .slice(0, to.length).sort((a, b) => a.index - b.index)
    return going.map(({ ticket }, index) => [ ticket, to[index] ])
  }

  startMove() {
    this.moving = true
    this.moveTo.clear()
    this.draw()
    this.sync()
  }

  cancelMove() {
    this.moving = false
    this.moveTo.clear()
    this.draw()
    this.sync()
  }

  tapMove(seat, section) {
    if (this.moveTo.has(seat.id)) this.moveTo.delete(seat.id)
    else if (this.lit(seat, section) && this.moveTo.size < this.movers().length) this.moveTo.set(seat.id, { seat, section })
    else return
    this.draw()
    this.sync()
  }

  // ---- What the page says ----

  // "Orchestra F 7, F 8, and F 9" (each section named once).
  seatWords(list) {
    const groups = new Map()
    for (const { seat, section } of list) {
      if (!groups.has(section.id)) groups.set(section.id, { name: section.name, labels: [] })
      groups.get(section.id).labels.push(seat.label)
    }
    return [ ...groups.values() ].map(({ name, labels }) => `${name} ${sentence(labels)}`).join("; ")
  }

  sync() {
    const list = [ ...this.picked.values() ]
    // The bar and the three windows.
    this.barTarget.hidden = list.length === 0
    const cents = this.totalCents(list)
    const types = [ ...new Set(list.map(({ seat, section }) => this.tiers.get(this.tierId(seat, section))?.name).filter(Boolean)) ]
    const count = `${list.length} ${list.length === 1 ? "seat" : "seats"} picked:`
    // Pay what you can: the amount is chosen in the window, with the buyer.
    const pwyc = list.some(({ seat, section }) => this.tiers.get(this.tierId(seat, section))?.pwyc)
    const words = [ this.seatWords(list), sentence(types), list.length && !pwyc ? money(cents) : "" ].filter(Boolean).join(" · ")
    this.barCountTarget.textContent = count
    this.barWordsTarget.textContent = words
    this.seatsTargets.forEach((box) => { box.innerHTML = list.map(({ seat }) => `<input type="hidden" name="seat_ids[]" value="${seat.id}">`).join("") })
    this.windowWordsTargets.forEach((line) => { line.textContent = pwyc ? `${this.seatWords(list)}. ${sentence(types)}.` : `${this.seatWords(list)}. ${sentence(types)}, ${money(cents)} at full price.` })

    // The order panel.
    const order = this.orderId ? this.orders[this.orderId] : null
    this.orderTarget.hidden = !order
    if (order) {
      this.orderSeatTarget.textContent = `${this.tapped.section.name} ${this.tapped.seat.label}`
      this.orderSoldTarget.textContent = order.sold
      this.orderNameTarget.textContent = order.name
      this.orderPartyTarget.textContent = [ order.party === 1 ? "One seat" : `Party of ${order.party}`, order.seats, order.types, order.total ].join(" · ")
      this.orderLinkTarget.href = order.url
      this.refundTarget.hidden = !order.refund_url
      if (order.refund_url) this.refundLinkTarget.href = order.refund_url
      this.orderButtonsTarget.hidden = this.moving
      this.moveBoxTarget.hidden = !this.moving
      if (this.moving) this.syncMove()
    }

    // The hold a held seat belongs to.
    this.holdTargets.forEach((row) => row.classList.toggle("bg-amber-50", Number(row.dataset.holdId) === this.holdId))
  }

  syncMove() {
    const movers = this.movers()
    const pairs = this.pairs()
    const to = pairs.map(([ , entry ]) => entry)
    this.moveInputsTarget.innerHTML = pairs.map(([ ticket, { seat } ]) =>
      `<input type="hidden" name="ticket_ids[]" value="${ticket.id}"><input type="hidden" name="seat_ids[]" value="${seat.id}">`).join("")
    this.moveButtonTarget.disabled = to.length === 0
    const many = movers.length === 1 ? "the seat" : `the ${movers.length} seats`
    this.moveWordsTarget.textContent = to.length === 0
      ? `Tap ${many} to move them to. The seats outlined in pink are open in the same zone.`
      : `${sentence(pairs.map(([ ticket ]) => ticket.label))} ${pairs.length === 1 ? "moves" : "move"} to ${sentence(to.map(({ seat }) => seat.label))}.` +
        (to.length < movers.length ? ` Tap ${movers.length - to.length} more, or move ${to.length === 1 ? "this one" : "these"} alone.` : "")
  }
}
