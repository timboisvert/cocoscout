// The Add modal: "What are you adding?", then that thing's profile on the
// left and a live picture of it on the right, which redraws with each
// change. Edit opens the same modal on a thing already on the chart, filled
// in. The fields and their words are in the page; a field says what it sets
// with data-add-field (a checkbox that is one yes or no also has
// data-add-flag). A part of the page shown only for some choices says which
// with data-add-when ("shape=curved", "arrangement!=grid,arrangement!=line").

import { drawChart } from "controllers/lib/seat_chart_svg"
import { openModal, closeModal } from "seat_designer/modal"
import { toPayload, seatClass } from "seat_designer/payload"
import { usualSides } from "seat_designer/geometry/tables"
import { build, tidy, words, sweepWords, rowCounts, profileOf, freeName, nextTable, aroundWhat, box, DEFAULTS, LABEL_KINDS, SEAT_PITCH, ROW_PITCH } from "seat_designer/build"
import { aroundFits } from "seat_designer/geometry/around"
import { union } from "seat_designer/geometry/transform"

const TITLES = { rows: "Add rows of seats", tables: "Add tables", standing: "Add a standing area", stage: "Add a stage", other: "Add something else" }

export class AddModal {
  constructor(element, { store, onAccept }) {
    Object.assign(this, { element, store, onAccept })
    this.title = element.querySelector("[data-add-title]")
    this.picture = element.querySelector("[data-add-picture]")
    this.summary = element.querySelector("[data-add-words]")
    this.lockedNote = element.querySelector("[data-add-locked]")
    this.acceptWords = element.querySelector("[data-designer-do='add-accept'] span")
    element.addEventListener("change", (event) => {
      if (event.target.matches("[data-add-kind]")) this.choose(event.target.value)
      else if (event.target.matches("[data-add-field='kind']")) this.otherKind(event.target.value)
      else if (event.target.matches("[data-add-field='ownCounts']")) this.ownCounts(event.target.checked)
      else if (this.pane === "rows" && event.target.matches("[data-add-field='shape'], [data-add-field='around'], [data-add-field='reach'], [data-add-field='spacing']")) this.frontFits()
      else if (this.pane === "tables" && event.target.matches("[data-add-field='shape']")) this.fill({ sides: usualSides(event.target.value) })
      this.draw()
    })
    element.addEventListener("input", () => this.draw())
  }

  // "What are you adding?"
  open() {
    this.prior = null
    this.start()
    openModal(this.element, { onAccept: () => this.accept() })
  }

  // Rows of seats around a stage or another shape already on the chart.
  around(label) {
    this.prior = null
    for (const radio of this.element.querySelectorAll("[data-add-kind]")) radio.checked = radio.value === "rows"
    this.choose("rows", { shape: "around", around: label.key, rows: 2 })
    this.frontFits()
    this.draw()
    openModal(this.element, { onAccept: () => this.accept() })
  }

  // The stages and other shapes rows can go around, in the rows pane's
  // list. `kept` is the key of one that is no longer on the chart, which a
  // block of rows was set out around: it stays in the list, so that
  // changing the block's name does not set its rows out again.
  shapes(kept = null) {
    const labels = this.store.doc.labels.filter((label) => !["wall", "words", "entrance"].includes(label.kind))
    const select = this.element.querySelector("[data-add-field='around']")
    const twice = (label) => labels.filter((one) => one.text === label.text).length > 1
    const options = labels.map((label) => [label.key, twice(label) ? `${label.text} (${labels.filter((one) => one.text === label.text).indexOf(label) + 1})` : label.text])
    if (kept && !labels.some((label) => label.key === kept)) options.push([kept, "A shape that is no longer on the chart"])
    select.replaceChildren(...options.map(([value, words]) => new Option(words, value)))
    this.element.querySelector("[data-add-needs='shapes']").classList.toggle("hidden", options.length === 0)
  }

  // Around a shape, the front row starts with the seats that fit along it.
  frontFits() {
    const list = this.field("around")
    if (!list.value && list.options.length) list.selectedIndex = 0
    const raw = this.raw()
    const stage = aroundWhat(tidy(raw), this.store.doc)
    if (!stage || raw.ownCounts) return
    const p = tidy(raw)
    this.fill({ perRow: aroundFits(stage, 1, { reach: p.reach, pitch: SEAT_PITCH[p.spacing], rowPitch: ROW_PITCH[p.rowSpacing] })[0] })
  }

  // A thing on the chart, to change it.
  edit(kind, thing) {
    this.prior = { kind, thing }
    this.pane = kind === "label" ? (thing.kind === "stage" ? "stage" : "other") : thing.kind
    const profile = profileOf(kind, thing)
    if (this.pane === "rows") this.shapes(profile.shape === "around" ? profile.around : null)
    this.fill(profile)
    const locked = kind === "section" && thing.locked && thing.kind !== "standing"
    for (const field of this.fields()) if ("addLayout" in field.dataset) field.disabled = locked
    this.lockedNote.classList.toggle("hidden", !locked)
    if (locked) this.lockedNote.textContent = `Tickets have been sold in ${thing.name}, so its seats keep their rows and numbers. Its name can still change.`
    this.title.textContent = `Change ${kind === "label" ? thing.text : thing.name}`
    this.acceptWords.textContent = "Save"
    this.show("profile")
    this.draw()
    openModal(this.element, { onAccept: () => this.accept() })
  }

  choose(pane, more = {}) {
    this.pane = pane
    const doc = this.store.doc
    const kind = pane === "other" ? "bar" : pane
    if (pane === "rows") this.shapes()
    const profile = { kind, ...DEFAULTS[kind], ...more }
    if (profile.name) profile.name = freeName(doc, profile.name)
    if (pane === "tables") profile.first = nextTable(doc)
    this.fill(profile)
    for (const field of this.fields()) field.disabled = false
    this.lockedNote.classList.add("hidden")
    this.title.textContent = TITLES[pane]
    this.acceptWords.textContent = "Add to the chart"
    this.show("profile")
    this.draw()
    this.fields()[0]?.focus()
    this.fields()[0]?.select?.()
  }

  // Bar to Entrance: the words and size go with it, unless they were changed.
  otherKind(kind) {
    const was = LABEL_KINDS.filter((one) => one !== "stage" && one !== kind).map((one) => DEFAULTS[one])
    const text = this.field("text")
    if (was.some((one) => one.text === text.value)) this.fill({ kind, ...DEFAULTS[kind] })
  }

  // Each row its own count: the list starts as the rows are now.
  ownCounts(on) {
    const list = this.field("counts")
    if (on && !list.value.trim()) list.value = rowCounts(tidy({ ...this.raw(), ownCounts: false }), this.store.doc).join(", ")
  }

  back() {
    if (!this.prior) this.start()
  }

  start() {
    for (const radio of this.element.querySelectorAll("[data-add-kind]")) radio.checked = false
    this.show("choose")
    this.title.textContent = "What are you adding?"
  }

  show(step) {
    this.step = step
    for (const part of this.element.querySelectorAll("[data-add-step]")) part.classList.toggle("hidden", part.dataset.addStep !== step)
    for (const part of this.element.querySelectorAll("[data-add-profile]")) part.classList.toggle("hidden", part.dataset.addProfile !== this.pane)
    this.element.querySelector("[data-add-back]").classList.toggle("hidden", step !== "profile" || !!this.prior)
    this.element.querySelector("[data-add-accept]").classList.toggle("hidden", step !== "profile")
  }

  fields() {
    return [...this.element.querySelectorAll(`[data-add-profile="${this.pane}"] [data-add-field]`)]
  }

  field(name) {
    return this.fields().find((field) => field.dataset.addField === name)
  }

  fill(profile) {
    for (const field of this.fields()) {
      if (!(field.dataset.addField in profile)) continue
      const value = profile[field.dataset.addField]
      if (field.type === "checkbox" && "addFlag" in field.dataset) field.checked = value === true
      else if (field.type === "checkbox") field.checked = (value || []).includes(field.value)
      else if (field.type === "radio") field.checked = field.value === String(value)
      else if (value != null) field.value = value
    }
  }

  read() {
    return tidy(this.raw())
  }

  // The fields as they stand, before anything is put in bounds.
  raw() {
    const profile = { kind: this.pane }
    for (const field of this.fields()) {
      const name = field.dataset.addField
      if (field.type === "checkbox" && "addFlag" in field.dataset) profile[name] = field.checked
      else if (field.type === "checkbox") (profile[name] ||= []).push(...(field.checked ? [field.value] : []))
      else if (field.type === "radio") { if (field.checked) profile[name] = field.value }
      else profile[name] = field.value
    }
    if (this.pane === "other" && !LABEL_KINDS.includes(profile.kind)) profile.kind = "bar"
    return profile
  }

  // Show the parts of the profile that go with what is chosen.
  reveal() {
    const raw = this.raw()
    const holds = (condition) => {
      const [name, value] = condition.split(/!?=/)
      return (String(raw[name]) === value) !== condition.includes("!=")
    }
    const pane = this.element.querySelector(`[data-add-profile="${this.pane}"]`)
    for (const part of pane.querySelectorAll("[data-add-when]")) part.classList.toggle("hidden", !part.dataset.addWhen.split(",").every(holds))
    for (const says of pane.querySelectorAll("[data-add-says='sweep']")) says.textContent = sweepWords(parseInt(raw.sweep, 10) || 0).toLowerCase()
    const perRow = pane.querySelector("[data-add-words-for='perRow']")
    if (perRow) perRow.textContent = raw.shape === "curved" && raw.grow ? "Seats in the front row" : "Seats in each row"
  }

  draw() {
    if (this.step !== "profile") return
    this.reveal()
    const profile = this.read()
    const doc = this.store.doc
    const thing = build(profile, { x: 0, y: 0, doc })
    const isLabel = LABEL_KINDS.includes(profile.kind)
    // Rows around a stage are drawn with the stage, where they will sit.
    const stage = isLabel ? null : aroundWhat(profile, doc)
    drawChart(this.picture, toPayload(isLabel ? { labels: [thing], sections: [] } : { labels: stage ? [stage] : [], sections: [thing] }), { seatClass })
    const room = union([box(isLabel ? "label" : "section", thing), ...(stage ? [box("label", stage)] : [])])
    this.picture.setAttribute("viewBox", `${room.x - 16} ${room.y - 12} ${room.width + 32} ${room.height + 24}`)
    this.summary.textContent = words(profile, doc)
  }

  accept() {
    if (this.step !== "profile") return
    const result = { profile: this.read(), prior: this.prior }
    closeModal(this.element)
    this.onAccept(result)
  }
}
