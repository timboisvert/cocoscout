import { Controller } from "@hotwired/stimulus"
import { drawChart, make, rowsOf, SEAT_RADIUS } from "controllers/lib/seat_chart_svg"

// Prices painted onto the room (Tim, 2026-12-08). A ticket type is a color:
// choose one, then drag across the rows, tables, and standing areas it
// covers. Dragging across rows the chosen type already has takes them back.
// A row has one owner. A lower price (Student) owns no seats; it is ticked
// as good in other types' zones.
//
// Nothing saves by itself: the painted map is kept in a hidden field
// (Ticketing::ZoneMap's shape) and goes with the form the painter sits in.
//
//   data-zone-painter-tiers-value  [{ id, name, price_cents, color }]
//   data-zone-painter-map-value    { owners: { tier: { section: "all" | [rows] } }, good_in: { tier: [tiers] } }
//   each svg target carries its chart in data-chart (Ticketing::ChartPayload)
const money = (cents) => `$${(cents / 100).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
const sentence = (list) => list.length < 3 ? list.join(" and ") : `${list.slice(0, -1).join(", ")}, and ${list[list.length - 1]}`
const count = (n, one, many = `${one}s`) => `${n} ${n === 1 ? one : many}`

export default class extends Controller {
  static targets = [ "svg", "input", "brush", "words", "fullHouse", "lower", "goodIn", "goodInBox", "hint" ]
  static values = { tiers: Array, map: Object }

  connect() {
    this.charts = this.svgTargets.map((svg) => ({ svg, chart: JSON.parse(svg.dataset.chart) }))
    this.sections = new Map()
    for (const { chart } of this.charts) for (const section of chart.sections) this.sections.set(section.id, { section, several: chart.sections.length > 1 })
    // "section:row" (a standing area is "section:*") => the type that owns it.
    this.owner = new Map()
    for (const [ tierId, parts ] of Object.entries(this.mapValue.owners || {})) {
      for (const [ sectionId, rows ] of Object.entries(parts)) {
        const found = this.sections.get(Number(sectionId))
        if (!found) continue
        for (const row of rows === "all" ? this.rowKeys(found.section) : rows) this.owner.set(`${sectionId}:${row}`, Number(tierId))
      }
    }
    this.goodIn = new Map(Object.entries(this.mapValue.good_in || {}).map(([ id, list ]) => [ Number(id), new Set(list) ]))
    this.brush = this.owningTiers[0]?.id ?? null
    this.render()
  }

  get owningTiers() { return this.tiersValue.filter((tier) => !this.goodIn.has(tier.id)) }
  tier(id) { return this.tiersValue.find((tier) => tier.id === id) }
  rowKeys(section) { return section.kind === "standing" ? [ "*" ] : [ ...rowsOf(section).keys() ] }

  // ---- The picture ----

  render() {
    for (const { svg, chart } of this.charts) this.draw(svg, chart)
    this.renderTypes()
    this.write()
  }

  draw(svg, chart) {
    const colorOf = (sectionId, row) => this.tier(this.owner.get(`${sectionId}:${row}`))?.color
    drawChart(svg, chart, {
      seatClass: (seat, section) => {
        if (seat.status === "killed") return "fill-gray-100 stroke-gray-200 text-gray-300"
        if (seat.kind === "wheelchair" || seat.kind === "companion") return "fill-sky-100 stroke-sky-400 text-sky-800"
        return colorOf(section.id, seat.row) ? "text-white" : "fill-white stroke-gray-400 text-gray-400 [stroke-dasharray:3_2]"
      },
      seatStyle: (seat, section) => {
        const color = colorOf(section.id, seat.row)
        if (!color || seat.status === "killed" || seat.kind === "wheelchair" || seat.kind === "companion") return null
        return `fill: ${color}; stroke: ${color}`
      },
      standingClass: (section) => colorOf(section.id, "*") ? "" : "fill-white stroke-gray-300 [stroke-dasharray:4_3]",
      standingWords: (section) => {
        const owner = this.tier(this.owner.get(`${section.id}:*`))
        return owner ? `${owner.name} · standing room for ${section.standing_capacity}` : `Standing room for ${section.standing_capacity} · no ticket type yet`
      },
      onStanding: (section, box) => {
        const color = colorOf(section.id, "*")
        if (color) box.setAttribute("style", `fill: ${color}22; stroke: ${color}`)
        this.arm(box, section.id, "*")
      },
      onTable: (top, section, shape) => {
        const color = colorOf(section.id, top.label)
        if (color) shape.setAttribute("style", `fill: ${color}22; stroke: ${color}`)
        // The table's top paints its table, as its chairs do.
        this.arm(shape, section.id, top.label)
      }
    })
    // The picture is framed around what is drawn, not the whole floor.
    if (svg.dataset.box) svg.setAttribute("viewBox", svg.dataset.box)
    // A wide strip over each row and a disc over each table, to paint by.
    for (const section of chart.sections) {
      if (section.kind === "standing") continue
      const group = svg.querySelector(`g[data-section-id='${section.id}']`)
      for (const [ row, seats ] of rowsOf(section)) {
        const xs = seats.map((seat) => seat.x)
        const ys = seats.map((seat) => seat.y)
        const pad = SEAT_RADIUS + 3
        const left = section.kind === "tables" ? Math.min(...xs) - pad : section.x
        // A turned or curved row is painted by a wide line through its
        // seats; a straight one by the strip it always had.
        const strip = section.kind !== "tables" && (section.rotation || section.free)
          ? make("polyline", { points: (seats.length > 1 ? seats : [ seats[0], seats[0] ]).map((seat) => `${seat.x},${seat.y}`).join(" "), fill: "none",
              "stroke-width": 2 * pad, "stroke-linecap": "round", "stroke-linejoin": "round", "pointer-events": "stroke", class: "stroke-transparent hover:stroke-gray-900/5" }, group)
          : make("rect", { x: left, y: Math.min(...ys) - pad, width: Math.max(...xs) + pad - left, height: Math.max(...ys) - Math.min(...ys) + 2 * pad,
              rx: section.kind === "tables" ? 14 : 4, class: "fill-transparent hover:fill-gray-900/5" }, group)
        this.arm(strip, section.id, row)
      }
    }
  }

  // Pressing a row starts a stroke; the stroke paints every row it crosses,
  // or takes rows back when it started on one the chosen type already had.
  arm(shape, sectionId, row) {
    shape.dataset.zoneKey = `${sectionId}:${row}`
    shape.classList.add("cursor-pointer", "touch-none")
    shape.addEventListener("pointerdown", (event) => {
      if (event.button > 0) return
      event.preventDefault()
      if (this.brush == null) return this.say("Choose a ticket type first.")
      const taking = this.owner.get(shape.dataset.zoneKey) === this.brush
      const stroke = (key) => {
        if (!key || (this.owner.get(key) === this.brush) !== taking) return
        if (taking) this.owner.delete(key); else this.owner.set(key, this.brush)
        this.render()
      }
      const move = (now) => stroke(document.elementFromPoint(now.clientX, now.clientY)?.dataset?.zoneKey)
      const up = () => {
        window.removeEventListener("pointermove", move)
        window.removeEventListener("pointerup", up)
        window.removeEventListener("pointercancel", up)
      }
      window.addEventListener("pointermove", move)
      window.addEventListener("pointerup", up)
      window.addEventListener("pointercancel", up)
      stroke(shape.dataset.zoneKey)
    })
  }

  say(words) {
    if (this.hasHintTarget) this.hintTarget.textContent = words
  }

  // ---- The ticket types ----

  choose(event) {
    const id = Number(event.currentTarget.dataset.tierId)
    if (this.goodIn.has(id)) return
    this.brush = id
    this.say("Drag across the rows it covers. Drag across them again to take them back.")
    this.render()
  }

  // A type becomes a lower price that owns no seats, or goes back to
  // owning its own.
  toggleLower(event) {
    const id = Number(event.currentTarget.dataset.tierId)
    if (event.currentTarget.checked) {
      this.goodIn.set(id, new Set())
      for (const [ key, owner ] of [ ...this.owner ]) if (owner === id) this.owner.delete(key)
      // Nothing is good in a lower price: untick it everywhere.
      for (const set of this.goodIn.values()) set.delete(id)
      if (this.brush === id) this.brush = this.owningTiers[0]?.id ?? null
    } else {
      this.goodIn.delete(id)
    }
    this.render()
  }

  toggleGoodIn(event) {
    const set = this.goodIn.get(Number(event.currentTarget.dataset.tierId))
    if (!set) return
    const other = Number(event.currentTarget.dataset.otherId)
    if (event.currentTarget.checked) set.add(other); else set.delete(other)
    this.render()
  }

  // What a type owns, by section, and how many it can sell.
  owned(tierId) {
    const parts = []
    let seats = 0
    let standing = 0
    for (const { section, several } of this.sections.values()) {
      const keys = this.rowKeys(section)
      const mine = keys.filter((row) => this.owner.get(`${section.id}:${row}`) === tierId)
      if (!mine.length) continue
      if (section.kind === "standing") {
        standing += section.standing_capacity
        parts.push(section.name)
        continue
      }
      seats += section.seats.filter((seat) => seat.status !== "killed" && mine.includes(seat.row)).length
      const noun = section.kind === "tables" ? "table" : "row"
      if (mine.length === keys.length) { parts.push(several ? `${section.name}, every ${noun}` : `Every ${noun}`); continue }
      const runs = []
      for (const row of mine) {
        const last = runs[runs.length - 1]
        if (last && keys.indexOf(row) === keys.indexOf(last[last.length - 1]) + 1) last.push(row); else runs.push([ row ])
      }
      const named = runs.map((run) => run.length > 2 ? `${run[0]} to ${run[run.length - 1]}` : sentence(run))
      parts.push(`${section.name}, ${mine.length > 1 ? `${noun}s` : noun} ${sentence(named)}`)
    }
    return { parts, seats, standing }
  }

  renderTypes() {
    let house = 0
    for (const tier of this.tiersValue) {
      const lower = this.goodIn.get(tier.id)
      const words = this.wordsTargets.find((el) => Number(el.dataset.tierId) === tier.id)
      const brush = this.brushTargets.find((el) => Number(el.dataset.tierId) === tier.id)
      if (lower) {
        const names = this.owningTiers.filter((other) => lower.has(other.id)).map((other) => other.name)
        if (words) words.textContent = names.length ? `A lower price, good in ${sentence(names)}` : "A lower price. Tick the ticket types it is good in."
      } else {
        const { parts, seats, standing } = this.owned(tier.id)
        house += (seats + standing) * tier.price_cents
        const size = [ seats ? count(seats, "seat") : null, standing ? `standing room for ${standing}` : null ].filter(Boolean).join(" and ")
        if (words) words.textContent = parts.length ? `${sentence(parts)} · ${size}` : "No seats yet"
      }
      if (brush) {
        brush.setAttribute("aria-pressed", !lower && tier.id === this.brush)
        brush.classList.toggle("opacity-60", !!lower)
      }
    }
    for (const box of this.lowerTargets) box.checked = this.goodIn.has(Number(box.dataset.tierId))
    for (const box of this.goodInBoxTargets) box.hidden = !this.goodIn.has(Number(box.dataset.tierId))
    for (const box of this.goodInTargets) {
      const set = this.goodIn.get(Number(box.dataset.tierId))
      const other = Number(box.dataset.otherId)
      box.checked = !!set?.has(other)
      // A lower price is good only in types that own seats.
      box.closest("label").hidden = this.goodIn.has(other)
    }
    if (this.hasFullHouseTarget) this.fullHouseTarget.textContent = money(house)
  }

  // The painted map, in the hidden field the form sends.
  write() {
    const owners = {}
    for (const tier of this.owningTiers) owners[tier.id] = {}
    for (const { section } of this.sections.values()) {
      const keys = this.rowKeys(section)
      const byTier = new Map()
      for (const row of keys) {
        const id = this.owner.get(`${section.id}:${row}`)
        if (id == null || !owners[id]) continue
        byTier.set(id, [ ...(byTier.get(id) || []), row ])
      }
      for (const [ id, rows ] of byTier) owners[id][section.id] = rows.length === keys.length ? "all" : rows
    }
    const good = {}
    for (const [ id, set ] of this.goodIn) good[id] = [ ...set ].filter((other) => !this.goodIn.has(other))
    this.inputTarget.value = JSON.stringify({ owners, good_in: good })
  }
}
