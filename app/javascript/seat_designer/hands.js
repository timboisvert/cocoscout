// What the pointer does on the chart.
//
// - A click selects a section or a label; Shift adds to what is selected;
//   a drag over empty floor draws a box around several.
// - Clicking again goes inward: a click inside the selected section takes
//   the table under it (or, in rows, the seat), and a click on a chair of
//   the selected table takes that chair.
// - A row's letter, in a selected section, takes the whole row; Shift and a
//   click adds a seat to the seats already selected.
// - A drag moves what is selected, snapping to the grid (Alt lets go of the
//   grid). One table or one chair can be dragged out of its arrangement.
// - The handle over a selected thing turns it, stopping every 15 degrees.
// - The wheel pans; with Ctrl or a pinch it zooms. Space and a drag, or the
//   middle button, pans too.

import { move, turnThing, resize, grabOf, anchor, middle, box, SNAP } from "seat_designer/build"
import { ROOM } from "seat_designer/view"

export { SNAP }
const SLOP = 4 // pixels a press may wander and still be a click
const TURN = 15

export class Hands {
  constructor({ svg, view, store, onView, onEdit }) {
    Object.assign(this, { svg, view, store, onView, onEdit })
    this.space = false
    this.drag = null
    svg.addEventListener("pointerdown", (event) => this.down(event))
    svg.addEventListener("pointermove", (event) => this.moved(event))
    svg.addEventListener("pointerup", (event) => this.up(event))
    svg.addEventListener("pointercancel", () => this.cancel())
    svg.addEventListener("dblclick", (event) => this.twice(event))
    svg.addEventListener("wheel", (event) => this.wheel(event), { passive: false })
  }

  // What is under the pointer, outermost first: the section or label, the
  // table (a press on its top or on one of its chairs), the seat.
  hit(event) {
    const top = event.target.closest?.("[data-pick]")?.dataset.pick
    if (!top) return null
    const found = this.store.find(top)
    const hit = { top, table: null, seat: null }
    if (found?.kind !== "section") return hit
    const section = found.thing
    const seatKey = event.target.closest("[data-seat-id]")?.dataset.seatId
    const seat = seatKey && section.seats.find((one) => one.key === seatKey)
    const label = seat && section.kind === "tables" ? seat.row : event.target.closest("[data-table]")?.dataset.table
    const table = label && (section.tables || []).find((one) => one.label === label)
    if (table) hit.table = `table:${section.key}:${table.key}`
    if (seat) hit.seat = `seat:${section.key}:${seat.key}`
    const row = !seat && event.target.closest("[data-row]")?.dataset.row
    if (row) hit.row = section.seats.filter((one) => one.row === row).map((one) => `seat:${section.key}:${one.key}`)
    return hit
  }

  // One step inward from what is selected, toward what was pressed: the
  // ids to select, or null.
  inward(hit, from) {
    if (from === hit.top) return hit.table ? [hit.table] : hit.seat ? [hit.seat] : hit.row?.length ? hit.row : null
    if (from === hit.table) return hit.seat ? [hit.seat] : null
    return null
  }

  down(event) {
    if (event.button === 2) return
    // The drag keeps coming here when the pointer leaves the picture.
    try { this.svg.setPointerCapture(event.pointerId) } catch { /* a pointer the browser does not know: nothing to hold */ }
    const at = { x: event.clientX, y: event.clientY }
    if (event.button === 1 || this.space || this.view.preview) return (this.drag = { kind: "pan", at })
    if (event.target.dataset?.handle === "turn") return this.startTurn(at)
    if (event.target.dataset?.handle === "size") return this.startSize(at, event.target.dataset.edge)

    const hit = this.hit(event)
    if (!hit) return (this.drag = { kind: "box", at, from: this.view.toChart(at.x, at.y), had: event.shiftKey ? this.store.selected.filter(({ section }) => !section).map(({ id }) => id) : [] })
    if (event.shiftKey) {
      const seats = this.store.selected.length > 0 && this.store.selected.every(({ kind }) => kind === "seat")
      return seats && hit.seat ? this.store.toggleSeat(hit.seat) : this.store.toggle(hit.top)
    }

    const chain = [hit.seat, hit.table, hit.top].filter(Boolean)
    let id = chain.find((one) => this.store.selection.has(one))
    const already = !!id
    if (!id) {
      // Another table or chair of the same section is selected: stay inside it.
      const within = this.store.selected.some(({ section }) => section && `section:${section.key}` === hit.top)
      if (within && hit.row?.length) return this.store.select(hit.row)
      id = within ? hit.table || hit.seat || hit.top : hit.top
      this.store.select([id])
    }
    const found = this.store.find(id)
    this.drag = { kind: "move", at, id, hit, already, dx: 0, dy: 0, went: false, live: found.kind === "table" || found.kind === "seat", origin: anchor(found.kind, found.thing) }
  }

  startTurn(at) {
    const [found] = this.store.selected
    if (!found) return
    const center = middle(found.kind, found.thing)
    const point = this.view.toChart(at.x, at.y)
    this.drag = { kind: "turn", at, id: found.id, center, from: Math.atan2(point.y - center.y, point.x - center.x), base: found.thing.rotation || 0, went: false }
  }

  // An edge or a corner of a stage, a shape, or a standing area, dragged.
  startSize(at, edge) {
    const [found] = this.store.selected
    if (!found) return
    const { x, y, width, height, rotation } = found.thing
    const from = { x, y, width, height, rotation: rotation || 0 }
    this.drag = { kind: "size", at, id: found.id, edge, from, grab: grabOf(found.kind, from, edge, this.view.toChart(at.x, at.y)), went: false }
  }

  moved(event) {
    const drag = this.drag
    if (!drag) return
    const dx = event.clientX - drag.at.x
    const dy = event.clientY - drag.at.y

    if (drag.kind === "pan") {
      this.view.pan(dx, dy)
      drag.at = { x: event.clientX, y: event.clientY }
      return this.onView()
    }
    if (!drag.went && Math.hypot(dx, dy) < SLOP) return
    drag.went = true

    if (drag.kind === "turn") {
      const point = this.view.toChart(event.clientX, event.clientY)
      const swung = (Math.atan2(point.y - drag.center.y, point.x - drag.center.x) - drag.from) * 180 / Math.PI
      const step = event.altKey ? 1 : TURN
      const by = Math.round((drag.base + swung) / step) * step - drag.base
      return this.store.live(() => {
        const found = this.store.find(drag.id)
        turnThing(found.kind, found.thing, by, found.section)
        this.ontoFloor(found)
      })
    }

    if (drag.kind === "size") {
      const point = this.view.toChart(event.clientX, event.clientY)
      const step = !this.view.grid || event.altKey ? 0 : SNAP
      return this.store.live(() => {
        const found = this.store.find(drag.id)
        resize(found.kind, found.thing, drag.from, drag.edge, point, step, drag.grab)
        this.ontoFloor(found)
      })
    }

    if (drag.kind === "move" && drag.live) {
      // One table or one chair: the chart itself follows the pointer.
      const step = !this.view.grid || event.altKey ? 1 : this.store.find(drag.id).kind === "seat" ? 5 : SNAP
      const to = { x: Math.max(Math.round((drag.origin.x + dx / this.view.zoom) / step) * step, 12), y: Math.max(Math.round((drag.origin.y + dy / this.view.zoom) / step) * step, 12) }
      // Several selected seats go together.
      return this.store.live(() => {
        for (const found of this.store.selected) move(found.kind, found.thing, to.x - drag.origin.x, to.y - drag.origin.y, found.section)
      })
    }

    if (drag.kind === "move") {
      const by = this.snapped(drag.id, dx / this.view.zoom, dy / this.view.zoom, event.altKey)
      Object.assign(drag, by)
      this.view.nudge(by.dx, by.dy)
      return this.onView()
    }

    const to = this.view.toChart(event.clientX, event.clientY)
    const area = { x: Math.min(drag.from.x, to.x), y: Math.min(drag.from.y, to.y), width: Math.abs(to.x - drag.from.x), height: Math.abs(to.y - drag.from.y) }
    this.view.marquee(area)
    const inside = this.store.everything().filter((id) => { const found = this.store.find(id); return touches(box(found.kind, found.thing), area) })
    this.store.select([...new Set([...drag.had, ...inside])])
  }

  up(event) {
    const drag = this.drag
    this.drag = null
    if (!drag) return
    if (drag.kind === "box") {
      this.view.marquee(null)
      if (!drag.went && !event.shiftKey) this.store.select([])
    } else if (drag.kind === "turn" || drag.kind === "size" || (drag.kind === "move" && drag.live && drag.went)) {
      this.store.settle()
    } else if (drag.kind === "move" && !drag.went) {
      // A click on what is already selected goes one step inward; a click
      // on one of several selected things leaves only that one.
      const deeper = drag.already && this.inward(drag.hit, drag.id)
      if (deeper) this.store.select(deeper)
      else if (drag.already && this.store.selection.size > 1) this.store.select([drag.id])
    } else if (drag.kind === "move") {
      this.view.nudge(0, 0)
      if (drag.dx || drag.dy) this.store.change(() => { for (const { kind, thing } of this.store.selected) move(kind, thing, drag.dx, drag.dy) })
    }
    // The drag is over: the bar of icons comes back beside what is selected.
    this.onView()
  }

  cancel() {
    if (this.drag?.kind === "move" && !this.drag.live) this.view.nudge(0, 0)
    else this.store.settle()
    this.view.marquee(null)
    this.drag = null
    this.onView()
  }

  // Twice on a section's own floor, a standing area, or a label opens it
  // to change. (Twice on a table or a chair is two steps inward.)
  twice(event) {
    const hit = this.hit(event)
    if (hit && !hit.table && !hit.seat && !hit.row && !this.view.preview) this.onEdit(hit.top)
  }

  wheel(event) {
    event.preventDefault()
    if (event.ctrlKey || event.metaKey) this.view.zoomAt(this.view.zoom * Math.exp(-event.deltaY * 0.01), event.clientX, event.clientY)
    else this.view.pan(-event.deltaX, -event.deltaY)
    this.onView()
  }

  // How far the selection moves for a drag of (dx, dy): the thing that was
  // grabbed lands on the grid (unless the grid is off, or Alt is held), and
  // nothing leaves the floor.
  snapped(id, dx, dy, free = false) {
    const grabbed = this.store.find(id)
    const step = this.view.grid && !free ? SNAP : 1
    const point = anchor(grabbed.kind, grabbed.thing)
    const area = this.view.bounds(this.store.selected)
    const within = (delta, start, size) => Math.min(Math.max(delta, -start), ROOM - size - start)
    return {
      dx: within(Math.round((point.x + dx) / step) * step - point.x, area.x, area.width),
      dy: within(Math.round((point.y + dy) / step) * step - point.y, area.y, area.height)
    }
  }

  // A thing turned past the floor's top or left edge is slid back onto it.
  ontoFloor({ kind, thing, section }) {
    const owner = section || thing
    const area = box(section ? "section" : kind, owner)
    if (area.x < 0 || area.y < 0) move(section ? "section" : kind, owner, Math.max(-area.x, 0), Math.max(-area.y, 0))
  }
}

function touches(a, b) {
  return a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y
}
