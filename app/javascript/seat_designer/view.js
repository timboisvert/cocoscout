// The designer's picture: the room on a grid, edge to edge, drawn by the
// same code every other map uses (drawChart), inside a group that pans and
// zooms. Over it, a frame around each selected thing with a handle to turn
// it by, and the box being dragged out.

import { drawChart, make } from "controllers/lib/seat_chart_svg"
import { toPayload, seatClass, seatTitle } from "seat_designer/payload"
import { frame, box, sizable, SQUARE } from "seat_designer/build"
import { union } from "seat_designer/geometry/transform"

export const SMALLEST = 0.2
export const BIGGEST = 4
export const ROOM = 6000 // as far right and down as anything is placed
const FLOOR = 30000 // how far the floor is drawn past that, every way (a whole number of squares)
// What a chart with little on it is shown in: it is not blown up to fill the screen.
const LEAST = { width: 900, height: 540 }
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
    // The floor runs every way from the chart: there is no edge to design up to.
    const floor = { x: -FLOOR, y: -FLOOR, width: 2 * FLOOR + ROOM, height: 2 * FLOOR + ROOM }
    make("rect", { ...floor, class: "fill-white" }, this.world)
    this.lines = make("rect", { ...floor, fill: "url(#seat-designer-grid)", class: "pointer-events-none" }, this.world)
    this.origin = { x: 0, y: 0 }
    // 1 to 1 with the group around it; the chart spills past its little box.
    this.chart = make("svg", { x: 0, y: 0, width: 10, height: 10, overflow: "visible", style: "overflow: visible" }, this.world)
    this.overlay = make("g", { class: "pointer-events-none" }, this.world)
  }

  // ---- Drawing ----

  // The chart has been moved over to make room above it or to its left
  // (Store#roomFor): the picture moves back by as much, so nothing on the
  // screen moves.
  follow() {
    const to = this.store.doc.origin || { x: 0, y: 0 }
    if (to.x === this.origin.x && to.y === this.origin.y) return
    this.panX -= (to.x - this.origin.x) * this.zoom
    this.panY -= (to.y - this.origin.y) * this.zoom
    this.origin = { ...to }
    this.apply()
  }

  render() {
    this.follow()
    const doc = this.store.doc
    const drawn = drawChart(this.chart, toPayload(doc), { seatClass, seatTitle })
    this.groups = new Map()
    const arm = (kind, group, thing) => {
      const id = `${kind}:${thing.key}`
      this.groups.set(id, group)
      if (this.preview) return
      group.dataset.pick = id
      group.classList.add("cursor-move")
      group.prepend(make("rect", { ...this.outline(frame(kind, thing)), class: "fill-transparent stroke-transparent hover:stroke-gray-300", "vector-effect": "non-scaling-stroke" }))
    }
    for (const section of doc.sections) arm("section", drawn.sections.get(section.key), section)
    for (const label of doc.labels) arm("label", drawn.labels.get(label.key), label)
    this.drawSelection()
    this.apply()
  }

  // A rounded box a little past a frame, turned as the frame is.
  outline(own, past = 8) {
    return { x: own.x - past, y: own.y - past + 2, width: own.width + 2 * past, height: own.height + 2 * past - 4, rx: 8,
      transform: own.rotation ? `rotate(${own.rotation} ${own.x + own.width / 2} ${own.y + own.height / 2})` : null }
  }

  drawSelection() {
    this.overlay.replaceChildren()
    if (this.preview) return
    const selected = this.store.selected
    for (const { kind, thing, section } of selected) {
      const own = frame(kind, thing, section)
      const inside = kind === "table" || kind === "seat"
      make("rect", { ...this.outline(own, inside ? 3 : 8), ...(inside ? { rx: 14 } : { "stroke-dasharray": "6 4" }), "stroke-width": inside ? 2 : 1.5,
        "vector-effect": "non-scaling-stroke", class: inside ? "fill-pink-500/10 stroke-pink-500" : "fill-pink-500/5 stroke-pink-500" }, this.overlay)
    }
    // One section, label, or table: a handle over it, to turn it by.
    if (selected.length === 1 && selected[0].kind !== "seat") {
      const { kind, thing, section } = selected[0]
      const own = frame(kind, thing, section)
      const past = kind === "table" ? 3 : 8
      const stem = 20 / this.zoom
      const x = own.x + own.width / 2
      const top = own.y - past + 2
      const group = make("g", { transform: own.rotation ? `rotate(${own.rotation} ${x} ${own.y + own.height / 2})` : null }, this.overlay)
      make("line", { x1: x, y1: top, x2: x, y2: top - stem, "vector-effect": "non-scaling-stroke", class: "stroke-pink-500" }, group)
      make("circle", { cx: x, cy: top - stem, r: 6 / this.zoom, "data-handle": "turn", "vector-effect": "non-scaling-stroke",
        style: "pointer-events: all", class: "fill-white stroke-pink-500 cursor-grab" }, group)
      make("title", {}, group.lastChild, "Drag to turn. It stops every 15 degrees; hold Alt to turn freely.")
      // A stage, a shape, or a standing area: its edges and corners, to size it by.
      if (sizable(kind, thing)) {
        const around = this.outline(own)
        const half = 4.5 / this.zoom
        const cursors = { n: "cursor-ns-resize", s: "cursor-ns-resize", e: "cursor-ew-resize", w: "cursor-ew-resize", ne: "cursor-nesw-resize", sw: "cursor-nesw-resize", nw: "cursor-nwse-resize", se: "cursor-nwse-resize" }
        for (const edge of Object.keys(cursors)) {
          const hx = edge.includes("w") ? around.x : edge.includes("e") ? around.x + around.width : around.x + around.width / 2
          const hy = edge.includes("n") ? around.y : edge.includes("s") ? around.y + around.height : around.y + around.height / 2
          make("rect", { x: hx - half, y: hy - half, width: 2 * half, height: 2 * half, rx: 1.5 / this.zoom, "data-handle": "size", "data-edge": edge,
            "vector-effect": "non-scaling-stroke", style: "pointer-events: all", class: `fill-white stroke-pink-500 ${cursors[edge]}` }, group)
        }
      }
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
  marquee(area) {
    this.band?.remove()
    this.band = area ? make("rect", { ...area, rx: 2, "vector-effect": "non-scaling-stroke", class: "fill-pink-500/10 stroke-pink-400" }, this.world) : null
  }

  apply() {
    this.world.setAttribute("transform", `translate(${this.panX} ${this.panY}) scale(${this.zoom})`)
    this.lines.style.display = this.grid && !this.preview ? "" : "none"
  }

  // ---- Where things are ----

  get size() {
    const area = this.svg.getBoundingClientRect()
    return { left: area.left, top: area.top, width: area.width, height: area.height }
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

  // The room some found things take ({ kind, thing, section }); everything
  // on the chart when none are given.
  bounds(found = null) {
    const all = found || [...this.store.doc.sections.map((thing) => ({ kind: "section", thing })), ...this.store.doc.labels.map((thing) => ({ kind: "label", thing }))]
    return all.length ? union(all.map(({ kind, thing, section }) => box(kind, thing, section))) : null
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
    // Never past 100%, and a chart with little on it (a new one has only its
    // stage) is shown with a room's worth of floor around and below it.
    const found = this.bounds()
    const area = found
      ? { x: found.x - Math.max(LEAST.width - found.width, 0) / 2, y: found.y, width: Math.max(found.width, LEAST.width), height: Math.max(found.height, LEAST.height) }
      : { x: 0, y: 0, ...LEAST }
    const room = 70
    this.zoom = Math.min(Math.max(Math.min((width - 2 * room) / area.width, (height - 2 * room) / area.height), SMALLEST), 1)
    this.panX = (width - area.width * this.zoom) / 2 - area.x * this.zoom
    this.panY = (height - area.height * this.zoom) / 2 - area.y * this.zoom
    this.apply()
  }
}
