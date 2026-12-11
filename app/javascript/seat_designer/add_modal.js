// The Add modal: "What are you adding?", then that thing's profile on the
// left and a live picture of it on the right, which redraws with each
// change. Edit opens the same modal on a thing already on the chart, filled
// in. The fields and their words are in the page; a field says what it sets
// with data-add-field.

import { drawChart } from "controllers/lib/seat_chart_svg"
import { openModal, closeModal } from "seat_designer/modal"
import { toPayload, seatClass } from "seat_designer/payload"
import { build, tidy, words, profileOf, freeName, nextTable, DEFAULTS, LABEL_KINDS } from "seat_designer/build"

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

  // A thing on the chart, to change it.
  edit(kind, thing) {
    this.prior = { kind, thing }
    this.pane = kind === "label" ? (thing.kind === "stage" ? "stage" : "other") : thing.kind
    this.fill(profileOf(kind, thing))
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

  choose(pane) {
    this.pane = pane
    const doc = this.store.doc
    const kind = pane === "other" ? "bar" : pane
    const profile = { kind, ...DEFAULTS[kind] }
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
      const value = profile[field.dataset.addField]
      if (field.type === "checkbox") field.checked = (value || []).includes(field.value)
      else if (field.type === "radio") field.checked = field.value === String(value)
      else if (value != null) field.value = value
    }
  }

  read() {
    const profile = { kind: this.pane }
    for (const field of this.fields()) {
      const name = field.dataset.addField
      if (field.type === "checkbox") (profile[name] ||= []).push(...(field.checked ? [field.value] : []))
      else if (field.type === "radio") { if (field.checked) profile[name] = field.value }
      else profile[name] = field.value
    }
    if (this.pane === "other" && !LABEL_KINDS.includes(profile.kind)) profile.kind = "bar"
    return tidy(profile)
  }

  draw() {
    if (this.step !== "profile") return
    const profile = this.read()
    const thing = build(profile, { x: 0, y: 0 })
    const isLabel = LABEL_KINDS.includes(profile.kind)
    drawChart(this.picture, toPayload(isLabel ? { labels: [thing], sections: [] } : { labels: [], sections: [thing] }), { seatClass })
    this.picture.setAttribute("viewBox", `-16 -12 ${thing.width + 32} ${thing.height + 24}`)
    this.summary.textContent = words(profile)
  }

  accept() {
    if (this.step !== "profile") return
    const result = { profile: this.read(), prior: this.prior }
    closeModal(this.element)
    this.onAccept(result)
  }
}
