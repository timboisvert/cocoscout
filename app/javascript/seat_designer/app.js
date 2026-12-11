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
import { build, copy, move, turnThing, addChair, addSeat, lineUp, spaceEvenly, reframe, tableSeats, anchor, box, profileOf, layoutOf, applyFacts, handWork, SQUARE } from "seat_designer/build"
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
      if (what === "change" || what === "draw") this.view.render()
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
    // What the page arrived with (an alert from the server) is said, then put away.
    const arrived = this.part("toast").textContent.trim()
    if (arrived) this.say(arrived)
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
    this.act(button.dataset.designerDo, button)
  }

  act(what, button = null) {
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
      turn: () => this.turn(90),
      chair: () => this.chair(),
      seat: () => this.seat(),
      "line-left": () => this.line("left"),
      "line-center": () => this.line("center"),
      "line-right": () => this.line("right"),
      "line-top": () => this.line("top"),
      "line-middle": () => this.line("middle"),
      "line-bottom": () => this.line("bottom"),
      "space-across": () => this.space("across"),
      "space-down": () => this.space("down"),
      "copy-chart": () => this.copyChart(),
      around: () => { const [found] = this.store.selected; if (found?.kind === "label") this.add.around(found.thing) },
      mark: () => this.mark(),
      "mark-accept": () => this.marked(),
      order: () => this.order(),
      "order-up": () => this.reorder(button, -1),
      "order-down": () => this.reorder(button, 1),
      chart: () => openModal(this.modal("chart")),
      delete: () => this.deleteChart(),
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
    else if (key === "escape") this.outward()
    else if (key === "enter" && this.store.inside) this.act("mark")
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
    const thing = build(profile, { doc: this.store.doc })
    // Rows around a stage sit where the stage is. Anything else goes in the
    // middle of what is in view, or the nearest clear floor to it; on the
    // grid, on the floor.
    if (!(kind === "section" && thing.arrangement?.profile?.shape === "around")) {
      const at = this.clearFloor(thing.width, thing.height)
      move(kind, thing, at.x, at.y)
      const point = anchor(kind, thing)
      move(kind, thing, Math.round(point.x / SNAP) * SNAP - point.x, Math.round(point.y / SNAP) * SNAP - point.y)
    }
    this.store.change((doc) => (isLabel ? doc.labels : doc.sections).push(thing))
    this.store.select([`${kind}:${thing.key}`])
    this.intoView(box(kind, thing))
  }

  // Slide the picture so that an area of the chart is on the screen.
  intoView(area) {
    const { width, height } = this.view.size
    const from = this.view.toScreen(area.x, area.y)
    const to = this.view.toScreen(area.x + area.width, area.y + area.height)
    const room = 60
    const dx = to.x > width - room ? width - room - to.x : from.x < room ? room - from.x : 0
    const dy = to.y > height - room ? height - room - to.y : from.y < room + 40 ? room + 40 - from.y : 0
    if (dx || dy) { this.view.pan(dx, dy); this.placeBar() }
  }

  // The top left corner for a new thing of this size: the middle of the
  // view when nothing is there, else the nearest clear spot, looking
  // outward a square at a time.
  clearFloor(width, height) {
    const middle = this.view.middle
    const home = { x: Math.round((middle.x - width / 2) / SQUARE) * SQUARE, y: Math.round((middle.y - height / 2) / SQUARE) * SQUARE }
    const taken = this.store.everything().map((id) => { const found = this.store.find(id); return box(found.kind, found.thing) })
    const clear = ({ x, y }) => !taken.some((one) => x < one.x + one.width + 10 && x + width + 10 > one.x && y < one.y + one.height + 10 && y + height + 10 > one.y)
    for (let ring = 0; ring <= 60; ring++) {
      const spots = []
      for (let i = -ring; i <= ring; i++) {
        spots.push({ x: home.x + i * SQUARE, y: home.y + ring * SQUARE }, { x: home.x + i * SQUARE, y: home.y - ring * SQUARE },
          { x: home.x + ring * SQUARE, y: home.y + i * SQUARE }, { x: home.x - ring * SQUARE, y: home.y + i * SQUARE })
      }
      const found = spots.filter(clear).sort((a, b) => Math.hypot(a.x - home.x, a.y - home.y) - Math.hypot(b.x - home.x, b.y - home.y))[0]
      if (found) return found
    }
    return home
  }

  // Change. Only an option that sets where things sit lays the thing out
  // again; a new name, or a new order for best seats, leaves every seat
  // where it is. Tables and chairs placed by hand would go back to their
  // places, so that asks first.
  async changed(profile, prior) {
    const kind = prior.kind
    // The thing as it is on the chart now.
    const thing = this.store.find(`${kind}:${prior.thing.key}`)?.thing
    if (!thing) return
    const locked = kind === "section" && thing.locked && thing.kind !== "standing"
    const same = layoutOf(profile) === layoutOf(profileOf(kind, thing))
    if (!locked && !same && kind === "section" && handWork(thing)) {
      // After the key press that accepted the modal is over: the same Enter
      // would accept this question too.
      await new Promise((done) => setTimeout(done))
      const sure = await confirmDialog({ title: `Set out ${thing.name} again?`, confirmText: "Set it out again",
        message: `A table or a chair in ${thing.name} was placed by hand. This change sets all of ${thing.name} out again, so each one goes back to its usual place.` })
      if (!sure) return
    }
    this.store.change((doc) => {
      if (locked || same) return applyFacts(kind, thing, profile)
      const list = kind === "label" ? doc.labels : doc.sections
      list[list.findIndex((one) => one.key === thing.key)] = build(profile, { x: thing.x, y: thing.y, prior: thing, doc })
    })
    this.store.select([`${kind}:${thing.key}`])
  }

  edit(id) {
    const found = id && this.store.find(id)
    if (!found || found.section) return
    this.store.select([id])
    this.add.edit(found.kind, found.thing)
  }

  // Escape steps back out: from a chair to its table, to its section, to nothing.
  outward() {
    const [found] = this.store.selected
    if (!found?.section) return this.store.select([])
    const table = found.kind === "seat" && (found.section.tables || []).find((one) => one.label === found.thing.row)
    this.store.select([table ? `table:${found.section.key}:${table.key}` : `section:${found.section.key}`])
  }

  // A quarter turn for each selected thing, about its own middle.
  turn(degrees) {
    const things = this.store.selected.filter(({ kind }) => kind !== "seat")
    if (!things.length) return
    this.store.change(() => {
      for (const found of things) {
        turnThing(found.kind, found.thing, degrees, found.section)
      }
    })
  }

  // One more chair at the selected table.
  chair() {
    const [found] = this.store.selected
    if (found?.kind !== "table") return
    if (tableSeats(found.section, found.thing).length >= 20) return this.say("A table has room for up to 20 chairs.")
    this.store.change(() => addChair(found.section, found.thing))
  }

  // The row every selected seat is in, when they are all in one row of seats.
  oneRow() {
    const picked = this.store.selected
    if (!picked.length || picked.some(({ kind, section }) => kind !== "seat" || section.kind !== "rows")) return null
    const { section, thing } = picked[0]
    return picked.every((one) => one.section === section && one.thing.row === thing.row) ? { section, name: thing.row } : null
  }

  // One more seat at the end of that row. It is left selected, so the next
  // one is a click away.
  seat() {
    const row = this.oneRow()
    if (!row) return
    const seats = this.store.doc.sections.reduce((sum, section) => sum + (section.seats || []).length, 0)
    if (seats >= 6000) return this.say("A chart can have up to 6,000 seats.")
    let added
    this.store.change(() => { added = addSeat(row.section, row.name) })
    if (added) this.store.select([`seat:${row.section.key}:${added.key}`])
  }

  // Several sections and shapes, lined up on one side or through their middles.
  line(to) {
    const things = this.store.selected
    if (this.store.inside || things.length < 2) return
    this.store.change(() => lineUp(things, to))
  }

  // Three or more, with the same room between each and the next.
  space(way) {
    const things = this.store.selected
    if (this.store.inside || things.length < 3) return
    this.store.change(() => spaceEvenly(things, way))
  }

  copy() {
    if (this.store.inside) return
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

  // The seats that what is selected inside a section stands for: a table's
  // chairs, or the seats themselves. => [{ seat, section }]
  pickedSeats() {
    return this.store.selected.flatMap(({ kind, thing, section }) => {
      if (kind === "table") return tableSeats(section, thing).map((seat) => ({ seat, section }))
      return kind === "seat" ? [{ seat: thing, section }] : []
    })
  }

  // One table (with its chairs), or one or several chairs, out of a section.
  removeInside(going) {
    const picked = this.pickedSeats()
    const sold = picked.filter(({ seat }) => seat.sold)
    if (sold.length) {
      const { seat, section } = sold[0]
      const name = going[0].kind === "table" ? `Table ${going[0].thing.label}` : `${section.name} ${seat.row} ${seat.number}`
      return this.say(going[0].kind === "table" ? `${name} has a seat on a ticket, so it can't be removed.` : `${name} is on a ticket, so it can't be removed. It can be marked not for sale.`)
    }
    const sections = [...new Set(picked.map(({ section }) => section))]
    // The last of a section takes the section with it, by the same rules.
    const emptied = sections.filter((section) => picked.filter((one) => one.section === section).length === section.seats.length)
    if (emptied.length) {
      this.store.select(emptied.map((section) => `section:${section.key}`))
      return this.remove()
    }
    const gone = new Set(picked.map(({ seat }) => seat.key))
    const tables = new Set(going.filter(({ kind }) => kind === "table").map(({ thing }) => thing.key))
    this.store.change(() => {
      for (const section of sections) {
        section.seats = section.seats.filter((seat) => !gone.has(seat.key))
        if (section.tables) section.tables = section.tables.filter((table) => !tables.has(table.key))
        section.arrangement = { ...(section.arrangement || {}), free: true, hand: true }
        reframe(section)
      }
    })
    this.store.select(sections.map((section) => `section:${section.key}`))
  }

  // ---- Seat marks ----

  // What the picked seats are (a wheelchair space, a companion seat, a
  // restricted view), whether they sell, and a note. Where the seats differ,
  // the modal leaves that part alone unless it is set.
  mark() {
    const seats = this.pickedSeats().map(({ seat }) => seat)
    if (!seats.length) return
    const modal = this.modal("mark")
    const same = (read) => seats.every((seat) => read(seat) === read(seats[0]))
    const kinds = same((seat) => seat.kind), killed = same((seat) => !!seat.killed), notes = same((seat) => seat.note || "")
    for (const radio of modal.querySelectorAll("[data-mark-kind]")) radio.checked = kinds && radio.value === seats[0].kind
    const check = modal.querySelector("[data-mark-killed]")
    check.checked = killed && !!seats[0].killed
    check.indeterminate = !killed
    const note = modal.querySelector("[data-mark-note]")
    note.value = notes ? seats[0].note || "" : ""
    note.dataset.mixed = notes ? "" : "1"
    modal.querySelector("[data-mark-mixed]").classList.toggle("hidden", kinds && killed && notes)
    const one = seats.length === 1
    modal.querySelector("[data-mark-title]").textContent = one ? `Mark seat ${seats[0].row} ${seats[0].number}` : `Mark ${seats.length} seats`
    modal.querySelector("[data-mark-legend]").textContent = one ? "This seat is" : "Each of these seats is"
    openModal(modal, { onAccept: () => this.marked() })
  }

  marked() {
    const modal = this.modal("mark")
    const kind = [...modal.querySelectorAll("[data-mark-kind]")].find((radio) => radio.checked)?.value
    const check = modal.querySelector("[data-mark-killed]")
    const note = modal.querySelector("[data-mark-note]")
    const words = note.value.replace(/\s+/g, " ").trim().slice(0, 120)
    const setNote = !note.dataset.mixed || words !== ""
    closeModal(modal)
    this.store.change(() => {
      for (const { seat } of this.pickedSeats()) {
        if (kind) seat.kind = kind
        if (!check.indeterminate) seat.killed = check.checked
        if (setNote) seat.note = words || null
      }
    })
  }

  // ---- Seat order ----

  order() {
    this.listOrder()
    openModal(this.modal("order"), { onAccept: () => closeModal(this.modal("order")) })
  }

  listOrder() {
    const modal = this.modal("order")
    const sections = this.store.doc.sections
    const row = modal.querySelector("[data-designer='order-row']")
    modal.querySelector("[data-designer='order-empty']").classList.toggle("hidden", sections.length > 0)
    modal.querySelector("[data-designer='order-list']").replaceChildren(...sections.map((section, at) => {
      const line = row.content.firstElementChild.cloneNode(true)
      line.dataset.key = section.key
      line.querySelector("[data-order-place]").textContent = at + 1
      line.querySelector("[data-order-name]").textContent = section.name
      const tables = (section.tables || []).length
      const seats = (section.seats || []).filter((seat) => !seat.killed).length
      line.querySelector("[data-order-words]").textContent = section.kind === "standing" ? `Standing room for ${section.standing_capacity}`
        : section.kind === "tables" ? `${seats} ${seats === 1 ? "seat" : "seats"} at ${tables} ${tables === 1 ? "table" : "tables"}` : `${seats} ${seats === 1 ? "seat" : "seats"} in rows`
      line.querySelector("[data-designer-do='order-up']").disabled = at === 0
      line.querySelector("[data-designer-do='order-down']").disabled = at === sections.length - 1
      return line
    }))
  }

  reorder(button, by) {
    const key = button?.closest("[data-key]")?.dataset.key
    this.store.change((doc) => {
      const at = doc.sections.findIndex((section) => section.key === key)
      const to = at + by
      if (at < 0 || to < 0 || to >= doc.sections.length) return
      const [moved] = doc.sections.splice(at, 1)
      doc.sections.splice(to, 0, moved)
    })
    this.listOrder()
    this.modal("order").querySelector(`[data-key="${key}"] [data-designer-do="${by < 0 ? "order-up" : "order-down"}"]:not(:disabled)`)?.focus()
  }

  // ---- The chart itself ----

  // The copy is made from the chart as it is saved, so a change still on
  // its way is saved first.
  async copyChart() {
    closeModal(this.modal("chart"))
    this.autosave.save()
    for (let tries = 0; tries < 60 && this.autosave.dirty; tries++) await new Promise((done) => setTimeout(done, 100))
    if (this.autosave.dirty) return this.say("This chart is not saved yet, so it can't be copied. Try again in a moment.")
    this.root.querySelector("[data-designer='copy-form']").requestSubmit()
  }

  async deleteChart() {
    closeModal(this.modal("chart"))
    const sure = await confirmDialog({ title: `Delete ${this.store.doc.name}?`, confirmText: "Delete", message: "The chart and every seat on it are deleted. Nothing sells on it yet, so nothing else changes." })
    if (sure) this.root.querySelector("[data-designer='delete-form']").requestSubmit()
  }

  async remove() {
    const going = this.store.selected
    if (!going.length) return
    if (going[0].section) return this.removeInside(going)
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
    const dx = x * step
    const dy = y * step
    this.store.change(() => { for (const { kind, thing, section } of things) move(kind, thing, dx, dy, section) })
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
    // Which icons: Change for one section or label; Add a chair for a
    // table, Add a seat for seats in one row; Copy for sections and labels;
    // Turn for anything but a chair; lining up for two or more sections and
    // labels, and spacing for three or more.
    const inside = this.store.inside
    this.part("edit").classList.toggle("hidden", things.length !== 1 || inside)
    this.part("mark").classList.toggle("hidden", !inside)
    this.part("around").classList.toggle("hidden", !(things.length === 1 && things[0].kind === "label" && !["wall", "words", "entrance"].includes(things[0].thing.kind)))
    this.part("chair").classList.toggle("hidden", things[0]?.kind !== "table")
    this.part("seat").classList.toggle("hidden", !this.oneRow())
    this.part("line").classList.toggle("hidden", inside || things.length < 2)
    this.part("space").classList.toggle("hidden", inside || things.length < 3)
    this.part("copy").classList.toggle("hidden", inside)
    this.part("turn").classList.toggle("hidden", things[0]?.kind === "seat")
    if (hide) return
    const area = this.view.bounds(things)
    // Clear of the handle that turns a single thing.
    const lift = things.length === 1 && things[0].kind !== "seat" ? 34 : 14
    const corner = this.view.toScreen(area.x + area.width + 8, area.y)
    corner.y -= lift
    const { width, height } = this.view.size
    bar.style.left = `${Math.min(Math.max(corner.x - bar.offsetWidth, 8), width - bar.offsetWidth - 8)}px`
    let top = corner.y - bar.offsetHeight - 8
    if (top < 8) {
      // No room above what is selected: under it, when there is room there.
      const under = this.view.toScreen(area.x, area.y + area.height).y + 14
      if (under + bar.offsetHeight <= height - 8) top = under
    }
    bar.style.top = `${Math.min(Math.max(top, 8), height - bar.offsetHeight - 8)}px`
  }
}

// "A, B, and C"
function sentence(list) {
  return list.length < 3 ? list.join(" and ") : `${list.slice(0, -1).join(", ")}, and ${list[list.length - 1]}`
}
