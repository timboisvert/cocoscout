import { Controller } from "@hotwired/stimulus"

// Keeps what someone has entered in a long form on their own device, so
// leaving the page, a reload, or a submit that fails (a page left open so
// long its session ended) never costs them their answers (Emmanuel's
// request, 2026-12-22). On the form: data-controller="form-draft" and a key
// that names the form and the person filling it in. What's kept is put back
// when the form is next opened, over whatever the page arrived with, since
// it is the newer of the two; give data-form-draft-since-value (the time
// the saved record last changed, in milliseconds) and an older draft is
// dropped in its favor.
//
// The page shown once the form has been sent forgets it: an element with
// the same key and data-form-draft-clear-value="true".
//
// Files, passwords, and hidden fields are never kept. A draft is dropped
// after two weeks.
const PREFIX = "form-draft:"
const KEEP_FOR = 14 * 24 * 60 * 60 * 1000

export default class extends Controller {
  static values = { key: String, clear: Boolean, since: Number }

  connect() {
    if (!this.hasKeyValue || !this.keyValue) return
    if (this.clearValue) return this.forget()

    this.later = () => { clearTimeout(this.timer); this.timer = setTimeout(() => this.save(), 400) }
    this.element.addEventListener("input", this.later)
    this.element.addEventListener("change", this.later)
    // Leaving the page keeps the last few keystrokes too.
    this.leaving = () => { if (this.timer) this.save() }
    window.addEventListener("pagehide", this.leaving)
    // After the page's other controllers have connected: they hear the
    // change events that putting the answers back sends.
    this.restoring = setTimeout(() => this.restore(), 0)
  }

  disconnect() {
    if (!this.later) return
    clearTimeout(this.restoring)
    if (this.timer) this.save()
    this.element.removeEventListener("input", this.later)
    this.element.removeEventListener("change", this.later)
    window.removeEventListener("pagehide", this.leaving)
  }

  get storageKey() { return PREFIX + this.keyValue }

  // The fields worth keeping, in the order they sit in the form.
  get fields() {
    return Array.from(this.element.elements || this.element.querySelectorAll("input, textarea, select")).filter(field =>
      field.name && !field.disabled && field.name !== "authenticity_token" &&
      !["hidden", "file", "password", "submit", "button", "reset", "image"].includes(field.type))
  }

  save() {
    clearTimeout(this.timer)
    this.timer = null
    const values = {}
    this.fields.forEach(field => {
      const list = (values[field.name] ||= [])
      if (field.type === "checkbox" || field.type === "radio") {
        if (field.checked) list.push(field.value)
      } else if (field.multiple && field.options) {
        Array.from(field.selectedOptions).forEach(option => list.push(option.value))
      } else {
        list.push(field.value)
      }
    })
    try {
      localStorage.setItem(this.storageKey, JSON.stringify({ at: Date.now(), values }))
    } catch (error) {
      // A full or closed-off store: the form works as it always did.
    }
  }

  restore() {
    let draft
    try {
      draft = JSON.parse(localStorage.getItem(this.storageKey) || "null")
    } catch (error) {
      draft = null
    }
    if (!draft || !draft.values) return
    if (Date.now() - Number(draft.at || 0) > KEEP_FOR) return this.forget()
    // Sent or saved since, perhaps from another device: the page has the newer answers.
    if (this.sinceValue && Number(draft.at || 0) < this.sinceValue) return this.forget()

    const seen = {}
    this.fields.forEach(field => {
      const kept = draft.values[field.name]
      if (!kept) return
      if (field.type === "checkbox" || field.type === "radio") {
        const checked = kept.includes(field.value)
        if (field.checked === checked) return
        field.checked = checked
        // A radio that is switched off says nothing; the one switched on does.
        if (checked || field.type === "checkbox") this.announce(field)
      } else if (field.multiple && field.options) {
        Array.from(field.options).forEach(option => { option.selected = kept.includes(option.value) })
        this.announce(field)
      } else {
        const index = seen[field.name] || 0
        seen[field.name] = index + 1
        const value = kept[index]
        if (value === undefined || field.value === value) return
        field.value = value
        // A select with no such choice any more keeps what the page gave it.
        if (field.value === value) this.announce(field)
      }
    })
  }

  announce(field) {
    field.dispatchEvent(new Event("input", { bubbles: true }))
    field.dispatchEvent(new Event("change", { bubbles: true }))
  }

  forget() {
    try {
      localStorage.removeItem(this.storageKey)
    } catch (error) {
      // Nothing was kept.
    }
  }
}
