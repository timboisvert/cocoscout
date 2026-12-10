import { Controller } from "@hotwired/stimulus"
import { drawChart, make } from "controllers/lib/seat_chart_svg"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// The seat chart's workspace (Tim, 2026-12-08: "a room you arrange, not a
// form you fill in"). What can be added is on the left, the room is in the
// middle, and whatever is picked is on the right.
//
// - A section or a label is dragged into place; a tap picks it and its
//   numbers show on the right. The arrow keys move what is picked.
// - A tap on a seat, a table top, or a row letter picks seats, to mark
//   them (wheelchair space, companion seat, restricted view, not for sale,
//   a note).
// - The list on the left is the order Best available offers the sections
//   in; it is dragged, or moved with its arrows.
//
// Every change is sent to Manage::SeatChartsController as JSON and answered
// with the whole chart (Ticketing::ChartPayload), which is drawn again, so
// the picture is always what was saved.
const ZOOMS = [ 50, 75, 100, 125, 150, 200 ]
const GRIP = `<svg class="w-3.5 h-3.5 shrink-0 text-gray-400 cursor-grab" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><circle cx="5" cy="3" r="1.4"/><circle cx="11" cy="3" r="1.4"/><circle cx="5" cy="8" r="1.4"/><circle cx="11" cy="8" r="1.4"/><circle cx="5" cy="13" r="1.4"/><circle cx="11" cy="13" r="1.4"/></svg>`
const ARROW = (d) => `<svg class="w-3.5 h-3.5" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" d="${d}"/></svg>`
const CHECK = `<svg class="w-3.5 h-3.5 mt-0.5 shrink-0 text-green-600" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="2.5" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" d="M4 10.5l4 4 8-9"/></svg>`
const DOT = `<svg class="w-3.5 h-3.5 mt-0.5 shrink-0 text-amber-500" viewBox="0 0 20 20" fill="currentColor" aria-hidden="true"><circle cx="10" cy="10" r="5"/></svg>`

const escape = (words) => String(words ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
// "A 1, A 2, and A 3"
const sentence = (list) => list.length < 3 ? list.join(" and ") : `${list.slice(0, -1).join(", ")}, and ${list[list.length - 1]}`

export default class extends Controller {
  static targets = [ "svg", "zoomWords", "zoomOut", "zoomIn", "name", "summary", "saved", "checks", "list", "listEmpty", "side",
    "previewButton", "previewNote", "nothing", "sectionPanel", "sectionKind", "field", "only", "sale", "shape", "tableSide", "locked",
    "labelPanel", "labelText", "seatBox", "seatWords", "kind", "killed", "note" ]
  static values = { payload: Object, url: String }

  connect() {
    this.chart = this.payloadValue
    this.sectionId = null
    this.labelId = null
    this.picked = new Set()
    this.zoom = 100
    this.preview = false
    // A press on the bare room lets go of whatever is picked.
    this.svgTarget.addEventListener("pointerdown", (event) => {
      if (event.target !== this.svgTarget || this.preview) return
      this.sectionId = this.labelId = null
      this.picked.clear()
      this.render()
    })
    this.render()
  }

  get section() { return this.chart.sections.find((section) => section.id === this.sectionId) }
  get label() { return (this.chart.labels || []).find((label) => label.id === this.labelId) }

  // [{ seat, section }] for every picked seat, in the chart's order.
  get pickedSeats() {
    const list = []
    for (const section of this.chart.sections) for (const seat of section.seats) if (this.picked.has(seat.id)) list.push({ seat, section })
    return list
  }

  // ---- The picture ----

  render() {
    if (!this.section) this.sectionId = null
    if (!this.label) this.labelId = null
    const live = new Set(this.chart.sections.flatMap((section) => section.seats.map((seat) => seat.id)))
    for (const id of [ ...this.picked ]) if (!live.has(id)) this.picked.delete(id)

    const several = this.chart.sections.filter((section) => section.kind !== "standing").length > 1
    this.drawn = drawChart(this.svgTarget, this.chart, {
      seatClass: (seat) => this.seatClass(seat),
      seatTitle: (seat, section) => this.seatTitle(seat, section, several),
      onRow: (row, section, letter) => { if (!this.preview) letter.classList.add("cursor-pointer") },
      onTable: (top, section, shape) => { if (!this.preview) shape.classList.add("cursor-pointer") }
    })
    if (!this.preview) this.arm()
    this.svgTarget.style.width = `${this.zoom}%`
    this.zoomWordsTarget.textContent = `${this.zoom}%`
    this.zoomOutTarget.disabled = this.zoom === ZOOMS[0]
    this.zoomInTarget.disabled = this.zoom === ZOOMS[ZOOMS.length - 1]
    this.summaryTarget.textContent = this.chart.summary
    this.renderChecks()
    this.renderList()
    this.renderPanel()
    this.renderSeatPanel()
  }

  seatClass(seat) {
    const hand = this.preview ? "" : " cursor-pointer"
    if (!this.preview && this.picked.has(seat.id)) return `fill-pink-600 stroke-pink-700 text-white${hand}`
    if (seat.status === "killed") return `fill-gray-100 stroke-gray-300 text-gray-400 [stroke-dasharray:3_2]${hand}`
    if (seat.kind === "wheelchair" || seat.kind === "companion") return `fill-sky-100 stroke-sky-400 text-sky-800${hand}`
    if (seat.kind === "restricted_view") return `fill-white stroke-gray-400 text-gray-500${hand}`
    return `fill-white stroke-gray-400 text-gray-700${hand}`
  }

  seatTitle(seat, section, several) {
    const bits = [ several ? `${section.name} ${seat.label}` : seat.label ]
    if (seat.kind === "wheelchair") bits.push("wheelchair space")
    if (seat.kind === "companion") bits.push("companion seat")
    if (seat.kind === "restricted_view") bits.push("restricted view")
    if (seat.status === "killed") bits.push("not for sale")
    if (seat.note) bits.push(seat.note)
    return bits.join(" · ")
  }

  // A frame behind each section and label, to grab it by, and the press
  // that starts a drag or a tap.
  arm() {
    const frame = (thing, picked) => make("rect", { x: thing.x - 8, y: thing.y - 6, width: thing.width + 16, height: thing.height + 12, rx: 8,
      "stroke-dasharray": picked ? "6 4" : null, "data-frame": "1",
      class: picked ? "fill-pink-50/50 stroke-pink-500" : "fill-transparent stroke-transparent hover:stroke-gray-300" })
    for (const section of this.chart.sections) {
      const group = this.drawn.sections.get(section.id)
      group.prepend(frame(section, section.id === this.sectionId))
      group.classList.add("cursor-move", "touch-none")
      group.addEventListener("pointerdown", (event) => this.press(event, { section }, group))
    }
    for (const label of this.chart.labels || []) {
      const group = this.drawn.labels.get(label.id)
      group.prepend(frame(label, label.id === this.labelId))
      group.classList.add("cursor-move", "touch-none")
      group.addEventListener("pointerdown", (event) => this.press(event, { label }, group))
    }
  }

  // Where a pointer is, in the chart's own units.
  point(event) {
    const matrix = this.svgTarget.getScreenCTM()
    if (!matrix) return { x: event.clientX, y: event.clientY }
    return new DOMPoint(event.clientX, event.clientY).matrixTransform(matrix.inverse())
  }

  // Held and moved, a section or a label is dragged; let go where it was
  // pressed, it is a tap on whatever was under the pointer.
  press(event, thing, group) {
    if (event.button > 0) return
    event.preventDefault()
    event.stopPropagation()
    const start = this.point(event)
    const seatId = Number(event.target.dataset.seatId) || null
    const row = event.target.dataset.table || event.target.dataset.row || null
    let by = null
    const move = (now) => {
      const at = this.point(now)
      const dx = Math.round(at.x - start.x)
      const dy = Math.round(at.y - start.y)
      if (!by && Math.hypot(dx, dy) < 5) return
      by = { dx, dy }
      group.setAttribute("transform", `translate(${dx} ${dy})`)
    }
    const up = () => {
      window.removeEventListener("pointermove", move)
      window.removeEventListener("pointerup", up)
      window.removeEventListener("pointercancel", up)
      if (by) this.drop(thing, by); else this.tap(thing, seatId, row)
    }
    window.addEventListener("pointermove", move)
    window.addEventListener("pointerup", up)
    window.addEventListener("pointercancel", up)
  }

  tap(thing, seatId, row) {
    if (thing.label) {
      this.labelId = thing.label.id
      this.sectionId = null
      this.picked.clear()
    } else {
      this.sectionId = thing.section.id
      this.labelId = null
      if (seatId) {
        if (this.picked.has(seatId)) this.picked.delete(seatId); else this.picked.add(seatId)
      } else if (row) {
        // A table top or a row letter picks every seat of it, or lets them go.
        const ids = thing.section.seats.filter((seat) => seat.row === row).map((seat) => seat.id)
        const all = ids.every((id) => this.picked.has(id))
        for (const id of ids) if (all) this.picked.delete(id); else this.picked.add(id)
      } else {
        this.picked.clear()
      }
    }
    this.render()
  }

  drop(thing, by) {
    this.picked.clear()
    if (thing.section) {
      this.sectionId = thing.section.id
      this.labelId = null
      this.send("PATCH", `/sections/${thing.section.id}`, { seat_section: { x: Math.max(0, thing.section.x + by.dx), y: Math.max(0, thing.section.y + by.dy) } })
    } else {
      this.labelId = thing.label.id
      this.sectionId = null
      this.send("PATCH", `/labels/${thing.label.id}`, { x: Math.max(0, thing.label.x + by.dx), y: Math.max(0, thing.label.y + by.dy) })
    }
  }

  // The arrow keys move the picked section or label (Shift: further).
  nudge(event) {
    const step = { ArrowLeft: [ -1, 0 ], ArrowRight: [ 1, 0 ], ArrowUp: [ 0, -1 ], ArrowDown: [ 0, 1 ] }[event.key]
    const thing = this.section ? { section: this.section } : this.label ? { label: this.label } : null
    if (!step || !thing || this.preview) return
    event.preventDefault()
    const far = event.shiftKey ? 30 : 10
    this.drop(thing, { dx: step[0] * far, dy: step[1] * far })
  }

  // ---- The server ----

  async send(method, path, body = {}) {
    this.say("Saving…")
    try {
      const response = await fetch(`${this.urlValue}${path}`, {
        method,
        headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" },
        body: JSON.stringify(body)
      })
      const data = await response.json()
      if (data.chart) this.chart = data.chart
      if (data.section_id) { this.sectionId = data.section_id; this.labelId = null; this.picked.clear() }
      if (data.label_id) { this.labelId = data.label_id; this.sectionId = null; this.picked.clear() }
      if (response.ok) this.say("Saved"); else this.say(data.error || "That could not be saved.", true)
    } catch (error) {
      this.say("That could not be saved. Check your connection, then try again.", true)
    }
    this.render()
    this.sentField = null
  }

  say(words, wrong = false) {
    this.savedTarget.textContent = words
    this.savedTarget.classList.toggle("text-red-600", wrong)
    this.savedTarget.classList.toggle("text-gray-500", !wrong)
  }

  // ---- The left: add, labels, and the order ----

  add(event) { this.send("POST", "/sections", { seat_section: { kind: event.params.kind } }) }
  addLabel(event) { this.send("POST", "/labels", { kind: event.params.kind }) }

  renderList() {
    const sections = this.chart.sections
    this.listEmptyTarget.hidden = sections.length > 0
    this.listTarget.replaceChildren()
    sections.forEach((section, index) => {
      const picked = section.id === this.sectionId
      const row = document.createElement("li")
      row.draggable = true
      row.dataset.id = section.id
      row.className = `flex items-center gap-1.5 pl-1.5 pr-2 py-1.5 rounded-lg border text-sm cursor-pointer ${picked ? "border-pink-300 bg-pink-50" : "border-gray-200 bg-white hover:bg-gray-50"}`
      const arrows = picked && sections.length > 1
        ? `<button type="button" data-move="-1" class="p-0.5 rounded text-gray-500 hover:bg-pink-100 disabled:opacity-30" aria-label="Move ${escape(section.name)} up" ${index === 0 ? "disabled" : ""}>${ARROW("M5 12l5-5 5 5")}</button>
           <button type="button" data-move="1" class="p-0.5 rounded text-gray-500 hover:bg-pink-100 disabled:opacity-30" aria-label="Move ${escape(section.name)} down" ${index === sections.length - 1 ? "disabled" : ""}>${ARROW("M5 8l5 5 5-5")}</button>` : ""
      row.innerHTML = `${GRIP}<span class="flex-1 min-w-0 truncate text-gray-900">${escape(section.name)}</span>${arrows}<span class="tabular-nums text-gray-500">${section.count}</span>`
      row.addEventListener("click", (event) => {
        const move = event.target.closest("[data-move]")
        if (move) return this.reorder(section.id, index + Number(move.dataset.move))
        this.sectionId = section.id
        this.labelId = null
        this.picked.clear()
        this.render()
      })
      row.addEventListener("dragstart", (event) => {
        this.dragged = section.id
        event.dataTransfer.effectAllowed = "move"
        event.dataTransfer.setData("text/plain", String(section.id))
      })
      row.addEventListener("dragover", (event) => { event.preventDefault(); row.classList.add("ring-2", "ring-pink-300") })
      row.addEventListener("dragleave", () => row.classList.remove("ring-2", "ring-pink-300"))
      row.addEventListener("drop", (event) => {
        event.preventDefault()
        if (this.dragged && this.dragged !== section.id) this.reorder(this.dragged, index)
        this.dragged = null
      })
      this.listTarget.appendChild(row)
    })
  }

  // Put one section at a place in the order (0 is the top), and save it.
  reorder(id, to) {
    const ids = this.chart.sections.map((section) => section.id).filter((other) => other !== id)
    ids.splice(Math.max(0, Math.min(to, ids.length)), 0, id)
    this.send("POST", "/order", { ids })
  }

  renderChecks() {
    const checks = this.chart.checks || []
    this.checksTarget.hidden = checks.length === 0
    this.checksTarget.innerHTML = checks.map(([ fine, words ]) => `<p class="flex items-start gap-1.5">${fine ? CHECK : DOT}<span>${escape(words)}</span></p>`).join("")
  }

  // ---- The top: the name, the zoom, and the buyer's view ----

  rename() { this.send("PATCH", "", { seat_chart: { name: this.nameTarget.value } }) }

  zoomIn() { this.zoomTo(1) }
  zoomOut() { this.zoomTo(-1) }
  zoomTo(step) {
    const at = ZOOMS.indexOf(this.zoom) + step
    if (at < 0 || at >= ZOOMS.length) return
    this.zoom = ZOOMS[at]
    this.render()
  }

  // The room with nothing to grab and nothing picked: what a buyer is shown.
  togglePreview() {
    this.preview = !this.preview
    this.previewButtonTarget.textContent = this.preview ? "Back to arranging" : "See it as a buyer"
    this.previewNoteTarget.hidden = !this.preview
    for (const side of this.sideTargets) {
      side.classList.toggle("opacity-40", this.preview)
      side.classList.toggle("pointer-events-none", this.preview)
    }
    this.render()
  }

  // ---- The right: the picked section or label ----

  renderPanel() {
    const section = this.section
    const label = this.label
    this.nothingTarget.hidden = !!(section || label)
    this.sectionPanelTarget.hidden = !section
    this.labelPanelTarget.hidden = !label
    if (label && document.activeElement !== this.labelTextTarget) this.labelTextTarget.value = label.text
    if (!section) return

    this.sectionKindTarget.textContent = section.kind_label
    for (const field of this.fieldTargets) {
      if (field.type === "checkbox") field.checked = String(section[field.dataset.field]) === "1"
      else if (document.activeElement !== field || field === this.sentField) field.value = section[field.dataset.field] ?? ""
      if (field.dataset.numbering) field.disabled = !!section.locked
    }
    for (const box of this.onlyTargets) box.hidden = !box.dataset.kinds.split(" ").includes(section.kind)
    // What goes with the way these tables sell.
    for (const box of this.saleTargets) box.hidden = !box.dataset.sales.split(" ").includes(section.table_sale)
    for (const button of this.shapeTargets) button.setAttribute("aria-pressed", button.dataset.shape === section.table_shape)
    for (const button of this.tableSideTargets) button.setAttribute("aria-pressed", (section.table_sides || []).includes(button.dataset.side))
    this.lockedTarget.hidden = !section.locked || section.kind === "standing"
  }

  // One field changed: send that field alone.
  changeField(event) {
    const section = this.section
    if (!section) return
    this.sentField = event.target
    const value = event.target.type === "checkbox" ? (event.target.checked ? "1" : "0") : event.target.value
    this.send("PATCH", `/sections/${section.id}`, { seat_section: { [event.target.dataset.field]: value } })
  }

  setShape(event) {
    if (this.section) this.send("PATCH", `/sections/${this.section.id}`, { seat_section: { table_shape: event.currentTarget.dataset.shape } })
  }

  // A side of each table gets its seats, or loses them. One side always keeps them.
  toggleSide(event) {
    const section = this.section
    if (!section) return
    const side = event.currentTarget.dataset.side
    const now = section.table_sides || []
    const next = now.includes(side) ? now.filter((one) => one !== side) : [ ...now, side ]
    if (next.length) this.send("PATCH", `/sections/${section.id}`, { seat_section: { table_sides: next.join(" ") } })
  }

  async removeSection() {
    const section = this.section
    if (!section) return
    const words = section.kind === "standing" ? "The standing area goes." : "Its seats go with it."
    if (!(await confirmDialog({ title: `Remove ${section.name}?`, message: `${words} This can't be undone.`, confirmText: "Remove" }))) return
    this.send("DELETE", `/sections/${section.id}`)
  }

  changeLabel() {
    if (this.label) this.send("PATCH", `/labels/${this.label.id}`, { text: this.labelTextTarget.value })
  }

  removeLabel() {
    if (this.label) this.send("DELETE", `/labels/${this.label.id}`)
  }

  // ---- The right: the picked seats ----

  renderSeatPanel() {
    const seats = this.pickedSeats
    const several = this.chart.sections.filter((section) => section.kind !== "standing").length > 1
    const names = seats.map(({ seat, section }) => several ? `${section.name} ${seat.label}` : seat.label)
    const shown = names.length > 6 ? [ ...names.slice(0, 5), `${names.length - 5} more` ] : names
    this.seatWordsTarget.textContent = seats.length
      ? `${seats.length === 1 ? "1 seat" : `${seats.length} seats`} picked: ${sentence(shown)}.`
      : "Pick a seat, a table, or a row's letter in the room to mark it."
    this.seatBoxTarget.classList.toggle("opacity-50", seats.length === 0)
    this.seatBoxTarget.classList.toggle("pointer-events-none", seats.length === 0)
    for (const button of this.kindTargets) button.setAttribute("aria-pressed", seats.length > 0 && seats.every(({ seat }) => seat.kind === button.dataset.kind))
    const off = seats.filter(({ seat }) => seat.status === "killed").length
    this.killedTarget.checked = seats.length > 0 && off === seats.length
    this.killedTarget.indeterminate = off > 0 && off < seats.length
    if (document.activeElement !== this.noteTarget) {
      const notes = new Set(seats.map(({ seat }) => seat.note || ""))
      this.noteTarget.value = notes.size === 1 ? [ ...notes ][0] : ""
    }
  }

  mark(change) {
    const ids = [ ...this.picked ]
    if (ids.length) this.send("PATCH", "/seats", { seat_ids: ids, ...change })
  }

  setKind(event) { this.mark({ kind: event.currentTarget.dataset.kind }) }
  setKilled() { this.mark({ killed: this.killedTarget.checked ? "1" : "0" }) }
  setNote() { this.mark({ note: this.noteTarget.value }) }

  clearPicks() {
    this.picked.clear()
    this.render()
  }
}
