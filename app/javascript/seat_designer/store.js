// The chart the designer is working on, kept whole in the browser: what is
// on it (labels and sections, as Ticketing::ChartDocument gives them), what
// is selected, and every earlier state, for undo.
//
//   store.change((doc) => { ... })   one step that can be undone
//   store.on((what) => { ... })      "change", "selection", "facts"
//
// A selected thing is named "section:<key>" or "label:<key>".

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

  // What undo keeps and the save sends: the things on the chart.
  content() { return { labels: this.doc.labels, sections: this.doc.sections } }

  change(mutate) {
    const was = JSON.stringify(this.content())
    mutate(this.doc)
    if (JSON.stringify(this.content()) === was) return false
    this.before.push(was)
    if (this.before.length > MOST_STEPS) this.before.shift()
    this.after = []
    this.touched()
    return true
  }

  get canUndo() { return this.before.length > 0 }
  get canRedo() { return this.after.length > 0 }
  undo() { this.step(this.before, this.after) }
  redo() { this.step(this.after, this.before) }

  step(from, to) {
    if (!from.length) return
    to.push(JSON.stringify(this.content()))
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
    this.doc = doc
    this.before = []
    this.after = []
    this.prune()
    this.emit("change")
  }

  // ---- What is selected ----

  find(id) {
    const [kind, key] = id.split(":")
    const thing = (kind === "label" ? this.doc.labels : this.doc.sections).find((one) => one.key === key)
    return thing ? { id, kind, thing } : null
  }

  get selected() { return [...this.selection].map((id) => this.find(id)).filter(Boolean) }

  select(ids) {
    this.selection = new Set(ids)
    this.prune()
    this.emit("selection")
  }

  toggle(id) {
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
