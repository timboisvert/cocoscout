// The chart the designer is working on, kept whole in the browser: what is
// on it (labels and sections, as Ticketing::ChartDocument gives them), what
// is selected, and every earlier state, for undo.
//
//   store.change((doc) => { ... })   one step that can be undone
//   store.live((doc) => { ... })     the same step, redone from its start each
//   store.settle()                   time a drag moves, then kept as one step
//   store.on((what) => { ... })      "change", "draw", "selection", "facts"
//
// A selected thing is named "section:<key>" or "label:<key>", or inside a
// section "table:<section key>:<key>" or "seat:<section key>:<key>".

import { box, move, SQUARE } from "seat_designer/build"

const MOST_STEPS = 200

export class Store {
  constructor(doc) {
    this.doc = doc
    this.selection = new Set()
    this.listeners = []
    this.before = []
    this.after = []
    this.version = 0 // counts changes, so the save knows what it has sent
  }

  on(listener) { this.listeners.push(listener) }
  emit(what) { for (const listener of this.listeners) listener(what) }

  // What the save sends: the things on the chart.
  content() { return { labels: this.doc.labels, sections: this.doc.sections } }

  // What undo keeps: the things on the chart, and how far the chart has
  // been moved over to make room above it and to its left (roomFor).
  kept() { return JSON.stringify({ ...this.content(), origin: this.doc.origin || { x: 0, y: 0 } }) }

  // The floor has no edge (Tim, 2026-12-11: "the left side and the top of
  // the page are all grey"): something put above or to the left of where
  // the chart starts stays where it was put, and everything on the chart
  // moves over by whole squares, so that nothing has a place below zero
  // and everything is on the grid as it was, with a square to spare (the
  // buyer's picture starts at zero). `origin` counts how far, for the view
  // to stay still (View#follow).
  roomFor() {
    const doc = this.doc
    const boxes = [...doc.sections.map((thing) => box("section", thing)), ...doc.labels.map((thing) => box("label", thing))]
    if (!boxes.length) return
    const over = (least) => (least < 0 ? Math.ceil((SQUARE - least) / SQUARE) * SQUARE : 0)
    const dx = over(Math.min(...boxes.map((one) => one.x)))
    const dy = over(Math.min(...boxes.map((one) => one.y)))
    if (!dx && !dy) return
    for (const thing of doc.sections) move("section", thing, dx, dy)
    for (const thing of doc.labels) move("label", thing, dx, dy)
    doc.origin = { x: (doc.origin?.x || 0) + dx, y: (doc.origin?.y || 0) + dy }
  }

  change(mutate) {
    const was = this.kept()
    mutate(this.doc)
    this.roomFor()
    if (this.kept() === was) return false
    this.before.push(was)
    if (this.before.length > MOST_STEPS) this.before.shift()
    this.after = []
    this.touched()
    return true
  }

  // A change that follows the pointer: each call starts again from the
  // chart as it was when the drag began, so the step is always "from there
  // to here". Nothing is saved or kept for undo until settle().
  live(mutate) {
    if (this.pending == null) this.pending = this.kept()
    else Object.assign(this.doc, JSON.parse(this.pending))
    mutate(this.doc)
    this.emit("draw")
  }

  settle() {
    if (this.pending == null) return
    const was = this.pending
    this.pending = null
    this.roomFor()
    if (this.kept() === was) return this.emit("draw")
    this.before.push(was)
    if (this.before.length > MOST_STEPS) this.before.shift()
    this.after = []
    this.touched()
  }

  get canUndo() { return this.before.length > 0 }
  get canRedo() { return this.after.length > 0 }
  undo() { this.step(this.before, this.after) }
  redo() { this.step(this.after, this.before) }

  step(from, to) {
    if (!from.length) return
    to.push(this.kept())
    Object.assign(this.doc, JSON.parse(from.pop()))
    this.touched()
  }

  touched() {
    this.version += 1
    this.prune()
    this.emit("change")
  }

  // The chart as the server has it, in place of this one (after a save the
  // server refused): nothing is left to undo.
  replace(doc) {
    // Its places are the ones this chart was sent with: the count of how
    // far the chart has moved over carries on.
    doc.origin = this.doc.origin
    this.doc = doc
    this.before = []
    this.after = []
    this.prune()
    this.emit("change")
  }

  // ---- What is selected ----

  // { id, kind, thing } and, for a table or a seat, the section it is in.
  find(id) {
    const [kind, key, inner] = id.split(":")
    if (kind === "label") {
      const thing = this.doc.labels.find((one) => one.key === key)
      return thing ? { id, kind, thing } : null
    }
    const section = this.doc.sections.find((one) => one.key === key)
    if (!section) return null
    if (kind === "section") return { id, kind, thing: section }
    const thing = (kind === "table" ? section.tables : section.seats)?.find((one) => one.key === inner)
    return thing ? { id, kind, thing, section } : null
  }

  // Whether what is selected is whole sections and labels (several can be),
  // or one table or seat inside a section.
  get inside() { return this.selected.some(({ kind }) => kind === "table" || kind === "seat") }

  get selected() { return [...this.selection].map((id) => this.find(id)).filter(Boolean) }

  select(ids) {
    this.selection = new Set(ids)
    this.prune()
    this.emit("selection")
  }

  // Shift and a click on a seat while seats are selected: one more seat,
  // or one fewer.
  toggleSeat(id) {
    this.selection.has(id) ? this.selection.delete(id) : this.selection.add(id)
    this.emit("selection")
  }

  // Shift and a click: add a section or label to what is selected, or
  // take it out.
  toggle(id) {
    if (this.inside) this.selection.clear()
    this.selection.has(id) ? this.selection.delete(id) : this.selection.add(id)
    this.emit("selection")
  }

  prune() {
    for (const id of [...this.selection]) if (!this.find(id)) this.selection.delete(id)
  }

  everything() {
    return [...this.doc.sections.map((section) => `section:${section.key}`), ...this.doc.labels.map((label) => `label:${label.key}`)]
  }
}
