// The designer's picture: the room on a grid, edge to edge, drawn by the
// same code every other map uses (drawChart), inside a group that pans and
// zooms. Over it, a frame around each selected thing and the box being
// dragged out.

import { drawChart, make } from "controllers/lib/seat_chart_svg"
import { toPayload, seatClass, seatTitle } from "seat_designer/payload"
import { frame, SQUARE } from "seat_designer/build"

export const SMALLEST = 0.2
export const BIGGEST = 4
export const ROOM = 6000 // the floor's edge: nothing is placed past it
const STEPS = [0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4]

export class View {
  constructor(svg, store) {
    this.svg = svg
    this.store = store
    this.zoom = 1
    this.panX = 40
    this.panY = 40
    this.grid = true
    this.preview = false
    this.groups = new Map()

    svg.replaceChildren()
    const defs = make("defs", {}, svg)
    const pattern = make("pattern", { id: "seat-designer-grid", width: SQUARE, height: SQUARE, patternUnits: "userSpaceOnUse" }, defs)
    make("path", { d: `M ${SQUARE} 0 H 0 V ${SQUARE}`, fill: "none", class: "stroke-gray-300", "stroke-width": 0.6 }, pattern)
    this.world = make("g", {}, svg)
    make("rect", { x: 0, y: 0, width: ROOM, height: ROOM, class: "fill-white" }, this.world)
    this.lines = make("rect", { x: 0, y: 0, width: ROOM, height: ROOM, fill: "url(#seat-designer-grid)", class: "pointer-events-none" }, this.world)
    // 1 to 1 with the group around it; the chart spills past its little box.
    this.chart = make("svg", { x: 0, y: 0, width: 10, height: 10, overflow: "visible", style: "overflow: visible" }, this.world)
    this.overlay = make("g", { class: "pointer-events-none" }, this.world)
  }

  // ---- Drawing ----

  render() {
    const doc = this.store.doc
    const drawn = drawChart(this.chart, toPayload(doc), { seatClass, seatTitle })
    this.groups = new Map()
    const arm = (id, group, thing) => {
      this.groups.set(id, group)
      if (this.preview) return
      const box = frame(thing)
      group.dataset.pick = id
      group.classList.add("cursor-move")
      group.prepend(make("rect", { x: box.x - 8, y: box.y - 6, width: box.width + 16, height: box.height + 12, rx: 8,
        class: "fill-transparent stroke-transparent hover:stroke-gray-300", "vector-effect": "non-scaling-stroke" }))
    }
    for (const section of doc.sections) arm(`section:${section.key}`, drawn.sections.get(section.key), section)
    for (const label of doc.labels) arm(`label:${label.key}`, drawn.labels.get(label.key), label)
    this.drawSelection()
    this.apply()
  }

  drawSelection() {
    this.overlay.replaceChildren()
    if (this.preview) return
    for (const { thing } of this.store.selected) {
      const box = frame(thing)
      make("rect", { x: box.x - 8, y: box.y - 6, width: box.width + 16, height: box.height + 12, rx: 8, "stroke-dasharray": "6 4", "stroke-width": 1.5,
        "vector-effect": "non-scaling-stroke", class: "fill-pink-500/5 stroke-pink-500" }, this.overlay)
    }
  }

  // What is selected follows the pointer while it is dragged; the chart
  // itself changes when it is let go.
  nudge(dx, dy) {
    const shift = dx || dy ? `translate(${dx} ${dy})` : null
    for (const id of this.store.selection) this.attr(this.groups.get(id), "transform", shift)
    this.attr(this.overlay, "transform", shift)
  }

  attr(element, name, value) {
    if (!element) return
    value == null ? element.removeAttribute(name) : element.setAttribute(name, value)
  }

  // The box dragged out over empty floor, in chart units; null to clear it.
  marquee(box) {
    this.band?.remove()
    this.band = box ? make("rect", { ...box, rx: 2, "vector-effect": "non-scaling-stroke", class: "fill-pink-500/10 stroke-pink-400" }, this.world) : null
  }

  apply() {
    this.world.setAttribute("transform", `translate(${this.panX} ${this.panY}) scale(${this.zoom})`)
    this.lines.style.display = this.grid && !this.preview ? "" : "none"
  }

  // ---- Where things are ----

  get size() {
    const box = this.svg.getBoundingClientRect()
    return { left: box.left, top: box.top, width: box.width, height: box.height }
  }

  toChart(clientX, clientY) {
    const { left, top } = this.size
    return { x: (clientX - left - this.panX) / this.zoom, y: (clientY - top - this.panY) / this.zoom }
  }

  // A chart point, from the picture's own top left corner.
  toScreen(x, y) {
    return { x: x * this.zoom + this.panX, y: y * this.zoom + this.panY }
  }

  get middle() {
    const { left, top, width, height } = this.size
    return this.toChart(left + width / 2, top + height / 2)
  }

  // The box around some things; around everything when none are given.
  bounds(things = null) {
    const all = things || [...this.store.doc.sections, ...this.store.doc.labels]
    if (!all.length) return null
    const boxes = all.map(frame)
    const x = Math.min(...boxes.map((box) => box.x))
    const y = Math.min(...boxes.map((box) => box.y))
    return { x, y, width: Math.max(...boxes.map((box) => box.x + box.width)) - x, height: Math.max(...boxes.map((box) => box.y + box.height)) - y }
  }

  // ---- Zoom and pan ----

  pan(dx, dy) {
    this.panX += dx
    this.panY += dy
    this.apply()
  }

  zoomAt(zoom, clientX = null, clientY = null) {
    const { left, top, width, height } = this.size
    const px = clientX == null ? left + width / 2 : clientX
    const py = clientY == null ? top + height / 2 : clientY
    const point = this.toChart(px, py)
    this.zoom = Math.min(Math.max(zoom, SMALLEST), BIGGEST)
    this.panX = px - left - point.x * this.zoom
    this.panY = py - top - point.y * this.zoom
    this.apply()
  }

  step(direction) {
    const next = direction > 0 ? STEPS.find((step) => step > this.zoom + 0.001) : [...STEPS].reverse().find((step) => step < this.zoom - 0.001)
    if (next) this.zoomAt(next)
  }

  // Everything on the chart in view, with room around it.
  fit() {
    const { width, height } = this.size
    if (!width || !height) return
    const box = this.bounds() || { x: 0, y: 0, width: 900, height: 500 }
    const room = 70
    this.zoom = Math.min(Math.max(Math.min((width - 2 * room) / box.width, (height - 2 * room) / box.height), SMALLEST), 1.5)
    this.panX = (width - box.width * this.zoom) / 2 - box.x * this.zoom
    this.panY = (height - box.height * this.zoom) / 2 - box.y * this.zoom
    this.apply()
  }
}
