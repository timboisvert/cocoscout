// The seat chart designer (Tim, 2026-12-10: "a very full screen thing ...
// a tool"): the chart is the page. What can be done is in the bar across
// the top and in a small bar of icons beside whatever is selected; options
// live in modals. Every change saves by itself and can be undone.
//
// The page (manage/seat_charts/design.html.erb) holds every word and every
// button; this ties them to the parts:
//   store     the chart, what is selected, undo
//   view      the picture, zoom and pan
//   hands     what the pointer does on the picture
//   autosave  sending the chart to the server
//   add modal what Add and Edit open
// A button says what it does with data-designer-do; a part of the page
// this fills in is named with data-designer.

import { Store } from "seat_designer/store"
import { View } from "seat_designer/view"
import { Hands, SNAP } from "seat_designer/hands"
import { Autosave } from "seat_designer/autosave"
import { AddModal } from "seat_designer/add_modal"
import { openModal, closeModal, modalOpen } from "seat_designer/modal"
import { build, copy, move, anchor, frame, SQUARE } from "seat_designer/build"
import { confirmDialog } from "controllers/lib/confirm_dialog"

export function start(root, options) {
  return new Designer(root, options)
}

class Designer {
  constructor(root, { document: doc, url }) {
    this.root = root
    this.store = new Store(doc)
    this.view = new View(this.part("canvas"), this.store)
    this.hands = new Hands({ svg: this.part("canvas"), view: this.view, store: this.store, onView: () => this.placeBar(), onEdit: (id) => this.edit(id) })
    this.autosave = new Autosave({ store: this.store, url, onState: (state, words) => this.saveState(state, words) })
    this.add = new AddModal(this.modal("add"), { store: this.store, onAccept: (result) => this.accepted(result) })

    this.store.on((what) => {
      if (what === "change") this.view.render()
      if (what === "selection") this.view.drawSelection()
      this.refresh()
    })
    this.listeners = [
      [root, "click", (event) => this.clicked(event)],
      [window, "keydown", (event) => this.key(event)],
      [window, "keyup", (event) => { if (event.code === "Space") this.space(false) }],
      [window, "resize", () => this.placeBar()],
      [window, "beforeunload", (event) => { if (this.autosave.dirty) { this.autosave.save(); event.preventDefault() } }]
    ]
    for (const [target, name, listener] of this.listeners) target.addEventListener(name, listener)

    this.view.render()
    this.view.fit()
    this.refresh()
  }

  stop() {
    for (const [target, name, listener] of this.listeners) target.removeEventListener(name, listener)
    this.autosave.save()
  }

  part(name) { return this.root.querySelector(`[data-designer="${name}"]`) }
  modal(name) { return this.root.querySelector(`[data-designer-modal="${name}"]`) }
  button(name) { return this.root.querySelector(`[data-designer-do="${name}"]`) }

  // ---- The bar, the buttons, the keys ----

  clicked(event) {
    const button = event.target.closest("[data-designer-do]")
    if (!button || button.disabled) return
    this.act(button.dataset.designerDo)
  }

  act(what) {
    const actions = {
      undo: () => this.store.undo(),
      redo: () => this.store.redo(),
      "zoom-in": () => this.view.step(1),
      "zoom-out": () => this.view.step(-1),
      fit: () => this.view.fit(),
      grid: () => { this.view.grid = !this.view.grid; this.view.apply() },
      preview: () => this.preview(!this.view.preview),
      add: () => this.add.open(),
      "add-back": () => this.add.back(),
      "add-accept": () => this.add.accept(),
      edit: () => this.edit([...this.store.selection][0]),
      copy: () => this.copy(),
      remove: () => this.remove(),
      rename: () => this.rename(),
      "rename-accept": () => this.renamed(),
      checks: () => openModal(this.modal("checks")),
      reload: () => window.location.reload()
    }
    actions[what]?.()
    this.refresh()
  }

  key(event) {
    if (modalOpen() || event.target.closest?.("input, textarea, select, [contenteditable]")) return
    const command = event.metaKey || event.ctrlKey
    const key = event.key.toLowerCase()
    if (event.code === "Space") { event.preventDefault(); return this.space(true) }
    if (this.view.preview) { if (key === "escape") this.act("preview"); return }
    const arrows = { arrowleft: [-1, 0], arrowright: [1, 0], arrowup: [0, -1], arrowdown: [0, 1] }

    if (command && key === "z") this.act(event.shiftKey ? "redo" : "undo")
    else if (command && key === "y") this.act("redo")
    else if (command && key === "d") this.act("copy")
    else if (command && key === "a") this.store.select(this.store.everything())
    else if (key === "delete" || key === "backspace") this.act("remove")
    else if (key === "escape") this.store.select([])
    else if (key === "enter" && this.store.selection.size === 1) this.act("edit")
    else if (arrows[key]) this.nudge(arrows[key], event.shiftKey ? 1 : SNAP)
    else return
    event.preventDefault()
  }

  space(down) {
    this.hands.space = down
    this.part("canvas").classList.toggle("cursor-grab", down)
  }

  // ---- What is done to the chart ----

  accepted({ profile, prior }) {
    if (prior) return this.changed(profile, prior)
    const isLabel = !["rows", "tables", "standing"].includes(profile.kind)
    const kind = isLabel ? "label" : "section"
    const thing = build(profile)
    // In the middle of what is in view, on the grid, on the floor.
    const middle = this.view.middle
    move(kind, thing, Math.max(Math.round((middle.x - thing.width / 2) / SQUARE) * SQUARE, 0), Math.max(Math.round((middle.y - thing.height / 2) / SQUARE) * SQUARE, 0))
    const point = anchor(kind, thing)
    move(kind, thing, Math.round(point.x / SNAP) * SNAP - point.x, Math.round(point.y / SNAP) * SNAP - point.y)
    this.store.change((doc) => (isLabel ? doc.labels : doc.sections).push(thing))
    this.store.select([`${kind}:${thing.key}`])
  }

  changed(profile, { kind, thing }) {
    this.store.change((doc) => {
      if (kind === "section" && thing.locked && thing.kind !== "standing") {
        thing.name = profile.name
        if (profile.bestOrder) thing.best_order = profile.bestOrder
        return
      }
      const list = kind === "label" ? doc.labels : doc.sections
      list[list.indexOf(thing)] = build(profile, { x: thing.x, y: thing.y, prior: thing })
    })
  }

  edit(id) {
    const found = id && this.store.find(id)
    if (!found) return
    this.store.select([id])
    this.add.edit(found.kind, found.thing)
  }

  copy() {
    const twins = []
    this.store.change((doc) => {
      for (const { kind, thing } of this.store.selected) {
        const twin = copy(doc, kind, thing)
        move(kind, twin, SQUARE, SQUARE)
        ;(kind === "label" ? doc.labels : doc.sections).push(twin)
        twins.push(`${kind}:${twin.key}`)
      }
    })
    if (twins.length) this.store.select(twins)
  }

  async remove() {
    const going = this.store.selected
    if (!going.length) return
    const sold = going.filter(({ kind, thing }) => kind === "section" && thing.locked).map(({ thing }) => thing.name)
    if (sold.length) return this.say(`${sentence(sold)} ${sold.length === 1 ? "has" : "have"} tickets sold, so ${sold.length === 1 ? "it" : "they"} can't be removed.`)

    const priced = going.filter(({ kind, thing }) => kind === "section" && thing.priced).map(({ thing }) => thing.name)
    if (priced.length) {
      const sure = await confirmDialog({ title: `Remove ${sentence(priced)}?`, confirmText: "Remove",
        message: `Prices are set on ${sentence(priced)}. Removing ${priced.length === 1 ? "it" : "them"} removes those prices too.` })
      if (!sure) return
    }
    const keys = new Set(going.map(({ thing }) => thing.key))
    this.store.change((doc) => {
      doc.sections = doc.sections.filter((section) => !keys.has(section.key))
      doc.labels = doc.labels.filter((label) => !keys.has(label.key))
    })
  }

  nudge([x, y], step) {
    const things = this.store.selected
    if (!things.length) return
    const box = this.view.bounds(things.map(({ thing }) => thing))
    const dx = Math.max(x * step, -box.x)
    const dy = Math.max(y * step, -box.y)
    this.store.change(() => { for (const { kind, thing } of things) move(kind, thing, dx, dy) })
  }

  preview(on) {
    this.view.preview = on
    if (on) this.store.select([])
    this.view.render()
  }

  rename() {
    const field = this.modal("rename").querySelector("input")
    field.value = this.store.doc.name
    openModal(this.modal("rename"), { onAccept: () => this.renamed() })
  }

  renamed() {
    const name = this.modal("rename").querySelector("input").value.replace(/\s+/g, " ").trim().slice(0, 80)
    closeModal(this.modal("rename"))
    if (!name || name === this.store.doc.name) return
    this.store.doc.name = name
    this.store.version += 1
    this.autosave.schedule()
    this.refresh()
  }

  // ---- What the page says ----

  saveState(state, words) {
    const saved = this.part("saved")
    saved.textContent = { saving: "Saving", saved: "Saved", waiting: words, refused: "Not saved", stale: "Not saved" }[state]
    saved.classList.toggle("text-amber-700", state !== "saved" && state !== "saving")
    if (state === "refused") this.say(words)
    if (state === "stale") openModal(this.modal("stale"))
  }

  say(words) {
    const toast = this.part("toast")
    toast.textContent = words
    toast.classList.remove("hidden")
    clearTimeout(this.toastTimer)
    this.toastTimer = setTimeout(() => toast.classList.add("hidden"), 7000)
  }

  refresh() {
    const doc = this.store.doc
    const preview = this.view.preview
    this.part("name").textContent = doc.name
    document.title = document.title.replace(/^.*?( · )/, `${doc.name}$1`)
    this.part("zoom").textContent = `${Math.round(this.view.zoom * 100)}%`
    this.part("summary").textContent = doc.summary || ""
    this.button("undo").disabled = !this.store.canUndo || preview
    this.button("redo").disabled = !this.store.canRedo || preview
    this.button("add").disabled = preview
    this.button("grid").setAttribute("aria-pressed", this.view.grid)
    this.button("preview").setAttribute("aria-pressed", preview)
    this.button("preview").querySelector("span").textContent = preview ? "Back to designing" : "See it as a buyer"
    this.part("empty").classList.toggle("hidden", doc.sections.length + doc.labels.length > 0 || preview)

    const open = (doc.checks || []).filter((check) => !check.fine)
    this.part("checks").classList.toggle("hidden", open.length === 0)
    this.button("checks").querySelector("span").textContent = `${open.length} ${open.length === 1 ? "thing" : "things"} to check`
    this.modal("checks").querySelector("[data-designer='check-list']").replaceChildren(...(doc.checks || []).map((check) => {
      const line = document.createElement("li")
      line.className = `flex items-start gap-2 text-sm ${check.fine ? "text-gray-600" : "text-gray-900"}`
      const dot = document.createElement("span")
      dot.className = `mt-1.5 h-2 w-2 shrink-0 rounded-full ${check.fine ? "bg-green-500" : "bg-amber-500"}`
      line.append(dot, check.words)
      return line
    }))
    this.placeBar()
  }

  // The small bar of icons sits just over the top right corner of whatever
  // is selected, and follows it.
  placeBar() {
    const bar = this.part("bar")
    const things = this.store.selected
    // A plain true or false: toggle() with undefined would flip the class.
    const hide = !things.length || this.view.preview || this.hands.drag?.went === true
    bar.classList.toggle("hidden", hide)
    this.part("zoom").textContent = `${Math.round(this.view.zoom * 100)}%`
    this.part("edit").classList.toggle("hidden", things.length !== 1)
    if (hide) return
    const box = this.view.bounds(things.map(({ thing }) => thing))
    const corner = this.view.toScreen(box.x + box.width + 8, box.y - 6)
    const { width, height } = this.view.size
    bar.style.left = `${Math.min(Math.max(corner.x - bar.offsetWidth, 8), width - bar.offsetWidth - 8)}px`
    bar.style.top = `${Math.min(Math.max(corner.y - bar.offsetHeight - 8, 8), height - bar.offsetHeight - 8)}px`
  }
}

// "A, B, and C"
function sentence(list) {
  return list.length < 3 ? list.join(" and ") : `${list.slice(0, -1).join(", ")}, and ${list[list.length - 1]}`
}
