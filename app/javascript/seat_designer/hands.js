// What the pointer does on the chart: a click selects, Shift adds to what
// is selected, a drag moves it (snapping to the grid), a drag over empty
// floor draws a box around several things, and the wheel pans (with Ctrl
// or a pinch, zooms). Space and a drag, or the middle button, pans too.

import { move, anchor, frame, SQUARE } from "seat_designer/build"
import { ROOM } from "seat_designer/view"

export const SNAP = SQUARE / 2
const SLOP = 4 // pixels a press may wander and still be a click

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

  picked(event) {
    return event.target.closest?.("[data-pick]")?.dataset.pick || null
  }

  down(event) {
    if (event.button === 2) return
    // The drag keeps coming here when the pointer leaves the picture.
    try { this.svg.setPointerCapture(event.pointerId) } catch { /* a pointer the browser does not know: nothing to hold */ }
    const at = { x: event.clientX, y: event.clientY }
    if (event.button === 1 || this.space || this.view.preview) return (this.drag = { kind: "pan", at })

    const id = this.picked(event)
    if (!id) return (this.drag = { kind: "box", at, from: this.view.toChart(at.x, at.y), had: event.shiftKey ? [...this.store.selection] : [] })
    if (event.shiftKey) return this.store.toggle(id)

    const already = this.store.selection.has(id)
    if (!already) this.store.select([id])
    this.drag = { kind: "move", at, id, already, dx: 0, dy: 0, went: false }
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

    if (drag.kind === "move") {
      const by = this.snapped(drag.id, dx / this.view.zoom, dy / this.view.zoom, event.altKey)
      Object.assign(drag, by)
      this.view.nudge(by.dx, by.dy)
      return this.onView()
    }

    const to = this.view.toChart(event.clientX, event.clientY)
    const box = { x: Math.min(drag.from.x, to.x), y: Math.min(drag.from.y, to.y), width: Math.abs(to.x - drag.from.x), height: Math.abs(to.y - drag.from.y) }
    this.view.marquee(box)
    const inside = this.store.everything().filter((id) => touches(frame(this.store.find(id).thing), box))
    this.store.select([...new Set([...drag.had, ...inside])])
  }

  up(event) {
    const drag = this.drag
    this.drag = null
    if (!drag) return
    if (drag.kind === "box") {
      this.view.marquee(null)
      if (!drag.went && !event.shiftKey) this.store.select([])
    } else if (drag.kind === "move" && !drag.went) {
      // A click on one of several selected things leaves only that one.
      if (drag.already && this.store.selection.size > 1) this.store.select([drag.id])
    } else if (drag.kind === "move") {
      this.view.nudge(0, 0)
      if (drag.dx || drag.dy) this.store.change(() => { for (const { kind, thing } of this.store.selected) move(kind, thing, drag.dx, drag.dy) })
    }
    // The drag is over: the bar of icons comes back beside what is selected.
    this.onView()
  }

  cancel() {
    if (this.drag?.kind === "move") this.view.nudge(0, 0)
    this.view.marquee(null)
    this.drag = null
    this.onView()
  }

  twice(event) {
    const id = this.picked(event)
    if (id && !this.view.preview) this.onEdit(id)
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
    const box = this.view.bounds(this.store.selected.map(({ thing }) => thing))
    const within = (delta, start, size) => Math.min(Math.max(delta, -start), ROOM - size - start)
    return {
      dx: within(Math.round((point.x + dx) / step) * step - point.x, box.x, box.width),
      dy: within(Math.round((point.y + dy) / step) * step - point.y, box.y, box.height)
    }
  }
}

function touches(a, b) {
  return a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y
}
