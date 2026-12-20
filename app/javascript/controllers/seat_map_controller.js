import { Controller } from "@hotwired/stimulus"
import { drawChart } from "controllers/lib/seat_chart_svg"

// "12 and 13", "12, 13, and 14"
const sentence = (list) => list.length < 3 ? list.join(" and ") : `${list.slice(0, -1).join(", ")}, and ${list[list.length - 1]}`

// Draws a date's seats from a JSON payload (Ticketing::Seating#payload) and
// lets people pick them: a buyer's picker (only free seats of a type for
// sale). The box office's map of a date is seat_desk_controller, and the
// chart's own workspace is the designer (seat_designer_controller). Picking fires
// "seat-map:change" with the picked seats; a form can mirror them into
// hidden inputs (inputsTarget) and a line of text (summaryTarget).
//
// data-seat-map-mode-value: "manage" (any open seat: the seats to hold on
// every date of a production), "buy" (free seats only, and only in
// sections with a tier).
// data-seat-map-max-value: how many seats may be picked (buy mode).
// data-seat-map-colors-value: true and an open seat wears its ticket type's
// color (its price), as the buyer's map does; a legend beside the map says
// which color is which price.
//
// Accessible seating (buy mode) is one quiet button: until it is on,
// wheelchair spaces and companion seats are not offered, unless they are
// the only seats of their type left. On, they are blue and can be picked,
// and the form says so (the hidden "accessible" field).
//
// Best available (buy mode) shows its seats before they are taken: how
// many, where (a price), and the best seats free together are found here,
// from the same picture, and picked. "Show me others" finds the next best,
// "Take these" sends the form. A party is never seated so that one empty
// seat is left beside it, while anything else is free.
//
// Tables that go to one party (a section's table_sale is "party" or
// "table"): the number under "How many are you?" is the party, one tap
// takes a table for it, and a table the party does not fit is grey with
// the taken ones. A whole-price table costs its one price whatever the
// party's size (the type's table_totals).
export default class extends Controller {
  static targets = ["svg", "inputs", "summary", "count", "total", "types", "accessible", "accessibleButton", "accessibleNote", "notice",
                    "form", "findCount", "found", "foundSeats", "foundWhere", "foundTotal", "findNote", "findOthers"]
  static values = { payload: Object, mode: { type: String, default: "manage" }, max: { type: Number, default: 0 }, name: { type: String, default: "seat_ids[]" },
                    colors: { type: Boolean, default: false }, picked: { type: Array, default: [] } }

  connect() {
    this.picked = new Map()
    this.tiers = new Map((this.payloadValue.tiers || []).map((tier) => [ tier.id, tier ]))
    this.access = false
    // Open seats of each type that are not accessible ones: while a type
    // has any, its accessible seats wait for someone who needs them.
    this.plainLeft = new Map()
    for (const section of this.payloadValue.sections || []) {
      for (const seat of section.seats || []) {
        if (seat.status !== "free" || this.accessibleSeat(seat)) continue
        const id = this.tierId(seat, section)
        this.plainLeft.set(id, (this.plainLeft.get(id) || 0) + 1)
      }
    }
    this.findSize = Math.min(2, this.findMost)
    this.findTierId = null
    this.findIndex = 0
    // Seats that start picked (a subscriber's own held seats, when the box
    // office finds them others).
    const start = new Set(this.pickedValue.map(Number))
    if (start.size) {
      for (const section of this.payloadValue.sections || []) {
        for (const seat of section.seats || []) if (start.has(seat.id) && seat.status === "free") this.picked.set(seat.id, { seat, section })
      }
    }
    this.draw()
    if (start.size) this.sync?.()
    // On a phone, Best available comes first: its tab is the one showing.
    if (this.hasFoundTarget && window.matchMedia("(max-width: 639px)").matches) {
      setTimeout(() => this.element.querySelector("[data-best-available-tab]")?.click(), 0)
    }
  }

  accessibleSeat(seat) { return seat.kind === "wheelchair" || seat.kind === "companion" }

  // A wheelchair space or companion seat a buyer is not offered right now.
  kept(seat, section) {
    return this.modeValue === "buy" && this.accessibleSeat(seat) && !this.access && this.payloadValue.access_kept !== false &&
      (this.plainLeft.get(this.tierId(seat, section)) || 0) > 0
  }

  toggleAccessible() {
    this.access = !this.access
    if (this.hasAccessibleTarget) this.accessibleTarget.value = this.access ? "1" : ""
    if (this.hasAccessibleButtonTarget) this.accessibleButtonTarget.setAttribute("aria-pressed", this.access)
    if (this.hasAccessibleNoteTarget) this.accessibleNoteTarget.hidden = !this.access
    if (!this.access) for (const [ id, { seat, section } ] of [ ...this.picked ]) if (this.kept(seat, section)) this.picked.delete(id)
    this.draw()
    this.sync()
  }

  // ---- Best available ----

  get findMost() { return this.maxValue > 0 ? this.maxValue : 10 }

  findFewer() { this.findHowMany(this.findSize - 1) }
  findMore() { this.findHowMany(this.findSize + 1) }

  findHowMany(size) {
    this.findSize = Math.max(1, Math.min(this.findMost, size))
    for (const count of this.findCountTargets) count.textContent = this.findSize
    this.findIndex = 0
    if (this.findTierId) return this.find()
    // The party changed: a table picked for the old number is let go, and
    // the room shows the tables the new party fits.
    if (!this.hasPartyTables) return
    for (const [ id, { section } ] of [ ...this.picked ]) if (this.partyTable(section)) this.picked.delete(id)
    this.draw()
    this.sync()
  }

  // ---- Tables that go to one party ----

  partyTable(section) { return section.kind === "tables" && (section.table_sale === "party" || section.table_sale === "table") }
  get hasPartyTables() { return (this.payloadValue.sections || []).some((section) => this.partyTable(section)) }
  tableSeats(seat, section) { return (section.seats || []).filter((other) => other.row === seat.row && other.status !== "killed") }
  tableOpen(seats) { return seats.every((seat) => seat.status === "free") }
  tableFewest(section, seats) { return section.table_sale === "party" ? Math.min(section.party_minimum || 1, seats.length) : 1 }
  tableName(row) { return /^T\d+$/.test(row) ? `Table ${row.slice(1)}` : `Table ${row}` }
  partyWords(section, seats) {
    const fewest = this.tableFewest(section, seats)
    return fewest === seats.length ? `a party of ${seats.length}` : `parties of ${fewest} to ${seats.length}`
  }

  // An open table this party fits (or any seat that is not at such a table).
  fits(seat, section) {
    if (!this.partyTable(section)) return true
    const seats = this.tableSeats(seat, section)
    if (!this.tableOpen(seats)) return true
    return this.findSize >= this.tableFewest(section, seats) && this.findSize <= seats.length
  }

  // One tap takes a table for the party, and a tap on a taken table gives it back.
  toggleTable(seat, section) {
    const seats = this.tableSeats(seat, section)
    const mine = seats.filter((other) => this.picked.has(other.id))
    this.say("")
    if (mine.length) {
      mine.forEach((other) => this.picked.delete(other.id))
    } else if (!this.fits(seat, section)) {
      return this.say(`${this.tableName(seat.row)} is for ${this.partyWords(section, seats)}. Change how many you are, or pick another table.`)
    } else if (this.maxValue > 0 && this.picked.size + this.findSize > this.maxValue) {
      return this.say(`Up to ${this.maxValue} tickets at a time.`)
    } else {
      seats.slice(0, this.findSize).forEach((other) => this.picked.set(other.id, { seat: other, section }))
    }
    this.draw()
    this.sync()
  }

  say(words) {
    if (!this.hasNoticeTarget) return words ? this.flash(words) : null
    this.noticeTarget.textContent = words
    this.noticeTarget.hidden = !words
  }

  // What the picked seats cost: each seat its price, and a whole-price
  // table its one price for the party sitting at it.
  totalCents(list) {
    let cents = 0
    const parties = new Map()
    for (const { seat, section } of list) {
      if (section.table_sale === "table" && section.kind === "tables") {
        const key = `${section.id}:${seat.row}`
        if (!parties.has(key)) parties.set(key, { tier: this.tiers.get(this.tierId(seat, section)), people: 0 })
        parties.get(key).people += 1
      } else {
        cents += this.priceCents(seat, section)
      }
    }
    for (const { tier, people } of parties.values()) cents += tier?.table_totals?.[people] ?? tier?.price_cents ?? 0
    return cents
  }

  // A price was chosen under "Where?".
  findIn(event) {
    this.findTierId = Number(event.currentTarget.value)
    this.findIndex = 0
    this.find()
  }

  findOthers() {
    this.findIndex += 1
    this.find()
  }

  take() {
    if (this.picked.size && this.hasFormTarget) this.formTarget.requestSubmit()
  }

  // Finds the seats, picks them (so the map shows them as yours), and says
  // where they are.
  find() {
    const choices = this.choices(this.findTierId, this.findSize)
    const tier = this.tiers.get(this.findTierId)
    this.picked.clear()
    if (!choices.length) {
      this.foundTarget.hidden = true
      this.findNoteTarget.hidden = false
      this.findNoteTarget.textContent = this.findSize === 1
        ? `There are no ${tier?.name || ""} seats left. Choose another price.`
        : `There aren't ${this.findSize} ${tier?.name || ""} seats left. Try fewer, or choose another price.`
      this.draw()
      this.sync()
      return
    }
    const choice = choices[this.findIndex % choices.length]
    for (const entry of choice.seats) this.picked.set(entry.seat.id, entry)
    this.draw()
    this.sync()
    this.findNoteTarget.hidden = true
    this.foundTarget.hidden = false
    this.foundSeatsTarget.textContent = `We found ${this.describe(choice.seats, { lower: true })}.`
    this.foundWhereTarget.textContent = this.where(choice, this.findIndex % choices.length === 0)
    const cents = this.totalCents(choice.seats)
    this.foundTotalTarget.textContent = tier?.pwyc ? (tier?.name || "") : `${tier?.name || ""} · $${(cents / 100).toFixed(2)}`
    if (this.hasFindOthersTarget) this.findOthersTarget.hidden = choices.length < 2
  }

  // Every place a party of `size` can sit at a price, best first, no seat
  // offered twice: blocks together in one row (the ones that leave no single
  // empty seat beside them first), or, when no row has the room, the best
  // seats one by one.
  choices(tierId, size) {
    const open = (seat, section) => seat.status === "free" && this.tierId(seat, section) === tierId && !this.kept(seat, section)
    const empty = (seat) => !!seat && seat.status === "free"
    const blocks = [], singles = []
    for (const section of this.payloadValue.sections || []) {
      if (section.kind === "standing") continue
      const rows = new Map()
      for (const seat of section.seats || []) {
        if (!rows.has(seat.row)) rows.set(seat.row, [])
        rows.get(seat.row).push(seat)
      }
      for (const row of rows.values()) {
        // Who sits beside whom is the seat numbers: a curved or turned row
        // is not in order of x.
        if (section.kind !== "tables") row.sort((a, b) => a.number - b.number)
        // A table that goes to one party: the whole table, when nobody has
        // it and the party fits; the smallest that fits is offered first.
        const live = row.filter((seat) => seat.status !== "killed")
        if (this.partyTable(section) && live.length && this.tableOpen(live)) {
          if (size >= this.tableFewest(section, live) && size <= live.length && live.every((seat) => this.tierId(seat, section) === tierId)) {
            blocks.push({ seats: live.slice(0, size).map((seat) => ({ seat, section })), together: true, lonely: false, section, place: "party",
                          table: this.tableName(live[0].row), rank: (live.length - size) * 1e9 + Math.min(...live.map((seat) => seat.rank || 0)) })
          }
          continue
        }
        row.forEach((seat) => { if (open(seat, section)) singles.push({ seat, section }) })
        for (let i = 0; i + size <= row.length; i++) {
          const block = row.slice(i, i + size)
          if (!block.every((seat) => open(seat, section))) continue
          const lonely = section.kind !== "tables" &&
            ((empty(row[i - 1]) && !empty(row[i - 2])) || (empty(row[i + size]) && !empty(row[i + size + 1])))
          const middle = Math.abs(i + (size - 1) / 2 - (row.length - 1) / 2) <= Math.max(1, row.length * 0.15)
          const end = i === 0 || i + size === row.length
          blocks.push({ seats: block.map((seat) => ({ seat, section })), together: true, lonely, section,
                        place: section.kind === "tables" ? "table" : middle ? "middle" : end ? "end" : "row",
                        rank: block.reduce((sum, seat) => sum + (seat.rank || 0), 0) })
        }
      }
    }
    blocks.sort((a, b) => (a.lonely - b.lonely) || (a.rank - b.rank))
    const used = new Set(), list = []
    for (const block of blocks) {
      if (block.seats.some(({ seat }) => used.has(seat.id))) continue
      block.seats.forEach(({ seat }) => used.add(seat.id))
      list.push(block)
    }
    if (list.length || size === 1) return list
    singles.sort((a, b) => (a.seat.rank || 0) - (b.seat.rank || 0))
    for (let i = 0; i + size <= singles.length; i += size) list.push({ seats: singles.slice(i, i + size), together: false })
    return list
  }

  // "Together, in the middle of the row. These are the best seats left at
  // this price."
  where(choice, best) {
    const one = choice.seats.length === 1
    const lead = one ? "" : "Together, "
    const cap = (words) => words.charAt(0).toUpperCase() + words.slice(1)
    if (choice.place === "party") return `${choice.table} is yours for the night.${best ? " It is the best table open for your party at this price." : ""}`
    if (!choice.together) return `${best ? "These are the best seats left at this price" : "These seats are free at this price"}, and they are not all together.`
    const place = { table: one ? "at this table." : "at one table.", middle: "in the middle of the row.", end: "at the end of the row.", row: "in one row." }[choice.place]
    const first = one && choice.place === "row" ? "" : cap(`${lead}${place}`)
    return [ first, best ? (one ? "This is the best seat left at this price." : "These are the best seats left at this price.") : "" ].filter(Boolean).join(" ")
  }

  // The ticket type that sells a seat: its own (a zone can be some rows of
  // a section), else its section's.
  tierId(seat, section) { return seat.tier_id ?? section.tier_id ?? null }
  priceCents(seat, section) { return this.tiers.get(this.tierId(seat, section))?.price_cents ?? section.price_cents ?? 0 }

  // The room is drawn by the shared picture (lib/seat_chart_svg); this says
  // how a seat looks here and what picking one does.
  draw() {
    drawChart(this.svgTarget, this.payloadValue, {
      // Where seats wear their price the legend names it; elsewhere the
      // section's caption does.
      caption: (section) => section.tier_name && !this.colorsValue
        ? `${section.name} · ${section.tier_name}${section.price_cents != null ? " · $" + (section.price_cents / 100).toFixed(2) : ""}` : section.name,
      seatClass: (seat, section) => this.seatClass(seat, section),
      seatStyle: (seat, section) => this.seatStyle(seat, section),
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
      // To a buyer a held seat is simply taken.
      case "held": return this.modeValue === "buy" ? "fill-gray-400 stroke-gray-500 text-white" : "fill-amber-200 stroke-amber-400 text-amber-900"
      // An empty seat at a party's table is not for sale tonight.
      case "closed": return "fill-gray-400 stroke-gray-500 text-white"
      default:
        // The rest of a table the party took: theirs too, and nobody else's.
        if (this.modeValue === "buy" && this.partyTable(section) && this.tableSeats(seat, section).some((other) => this.picked.has(other.id))) return "fill-pink-100 stroke-pink-300 text-pink-700"
        if (this.modeValue === "buy" && (!this.tierId(seat, section) || this.kept(seat, section) || !this.fits(seat, section))) return "fill-gray-200 stroke-gray-300 text-gray-400"
        if (this.accessibleSeat(seat)) return "fill-sky-100 stroke-sky-400 text-sky-800"
        if (this.color(seat, section)) return "text-white"
        if (seat.kind === "restricted_view") return "fill-white stroke-gray-400 text-gray-500"
        return "fill-white stroke-gray-400 text-gray-700"
    }
  }

  // An open seat's color: its ticket type's, when seats wear their price.
  color(seat, section) {
    if (!this.colorsValue || seat.status !== "free" || this.accessibleSeat(seat)) return null
    if (this.modeValue === "buy" && !this.fits(seat, section)) return null
    if (this.modeValue === "buy" && this.partyTable(section) && this.tableSeats(seat, section).some((other) => this.picked.has(other.id))) return null
    return this.tiers.get(this.tierId(seat, section))?.color || null
  }

  seatStyle(seat, section) {
    const color = this.picked.has(seat.id) ? null : this.color(seat, section)
    return color ? `fill: ${color}; stroke: ${color}` : null
  }

  seatTitle(seat, section) {
    const bits = [`${section.name} ${seat.label}`]
    if (seat.kind !== "standard") bits.push(seat.kind.replace("_", " "))
    if (seat.status === "sold") bits.push("sold")
    if (seat.status === "held") bits.push(`held: ${seat.hold?.name || ""}`)
    if (seat.status === "killed") bits.push("not for sale")
    if (seat.status === "closed") bits.push("taken")
    if (this.modeValue === "buy" && this.partyTable(section)) {
      const seats = this.tableSeats(seat, section)
      if (this.tableOpen(seats)) return `${this.tableName(seat.row)} · ${seats.length} seats · for ${this.partyWords(section, seats)}`
    }
    if (seat.note) bits.push(seat.note)
    return bits.join(" · ")
  }

  pickable(seat, section) {
    if (seat.status === "killed") return false
    if (this.modeValue === "buy") return seat.status === "free" && !!this.tierId(seat, section) && !this.kept(seat, section)
    return seat.status === "free"
  }

  toggle(seat, section, circle) {
    if (this.modeValue === "buy" && this.partyTable(section) && this.tableOpen(this.tableSeats(seat, section))) return this.toggleTable(seat, section)
    this.say("")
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
    if (this.hasSummaryTarget) this.summaryTarget.textContent = this.describe(list)
    if (this.hasTypesTarget) {
      const names = [ ...new Set(list.map(({ seat, section }) => this.tiers.get(this.tierId(seat, section))?.name).filter(Boolean)) ]
      this.typesTarget.textContent = sentence(names)
    }
    if (this.hasCountTarget) this.countTarget.textContent = list.length
    if (this.hasTotalTarget) {
      const cents = this.totalCents(list)
      // Pay what you can: the amount is chosen at checkout.
      const pwyc = list.some(({ seat, section }) => this.tiers.get(this.tierId(seat, section))?.pwyc)
      this.totalTarget.textContent = !list.length ? "" : pwyc ? "Pay what you can" : `$${(cents / 100).toFixed(2)}`
    }
    this.dispatch("change", { detail: { seats: list.map(({ seat, section }) => ({ id: seat.id, label: seat.label, section_id: section.id, tier_id: this.tierId(seat, section) })) } })
  }

  // "Orchestra, row E, seats 12 and 13": the picked seats by row or table.
  describe(list, { lower = false } = {}) {
    const several = (this.payloadValue.sections || []).filter((section) => section.kind !== "standing").length > 1
    const groups = new Map()
    for (const { seat, section } of list) {
      const key = `${section.id}:${seat.row}`
      if (!groups.has(key)) groups.set(key, { section, row: seat.row, numbers: [] })
      groups.get(key).numbers.push(seat.label.startsWith(`${seat.row} `) ? seat.label.slice(seat.row.length + 1) : seat.label)
    }
    const parts = [ ...groups.values() ].map(({ section, row, numbers }) => {
      numbers.sort((a, b) => Number(a) - Number(b))
      // A party's table is named whole: "Table 8 for 3".
      if (this.partyTable(section) && this.modeValue === "buy" && section.seats.filter((seat) => seat.row === row).every((seat) => seat.status === "free" || seat.status === "killed")) {
        const table = `${this.tableName(row)} for ${numbers.length}`
        return several ? `${section.name}, ${lower ? table.charAt(0).toLowerCase() + table.slice(1) : table}` : lower ? table.charAt(0).toLowerCase() + table.slice(1) : table
      }
      const where = `${section.kind === "tables" ? "table" : "row"} ${row}, ${numbers.length === 1 ? "seat" : "seats"} ${sentence(numbers)}`
      return several ? `${section.name}, ${where}` : lower ? where : where.charAt(0).toUpperCase() + where.slice(1)
    })
    return parts.join("; ")
  }

  flash(message) {
    if (this.hasSummaryTarget) this.summaryTarget.textContent = message
  }
}
