import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// The casting table, full screen: people against dates. A square opens what
// that person can be given on that date; choosing saves at once and can be
// undone. Zooming out far enough turns the squares small, so a whole season
// fits on the screen.
const STEPS = [25, 33, 40, 48, 60, 75, 90, 100, 125, 150]
const SMALL = 75 // below this the squares are small ones
const SIZES = { full: { first: 262, square: 204 }, small: { first: 132, square: 68 } }

export default class extends Controller {
  static targets = ["scroll", "grid", "zoom", "saved", "undo", "redo", "picker", "shade", "toast", "tally", "checks", "checksCount", "checksWord", "checksList", "chip", "date", "addForm"]
  static values = { id: Number, cellUrl: String, spotUrl: String, assignUrl: String, unassignUrl: String, columns: Number }

  connect() {
    this.done = []
    this.undone = []
    this.percent = Number(localStorage.getItem(`casting-table-${this.idValue}-zoom`)) || 0
    if (this.percent) this.draw()
    else this.fit()
    this.outside = (event) => {
      if (this.pickerTarget.hidden || this.pickerTarget.contains(event.target) || event.target.closest("[data-square], [data-action*='casting-table#open']")) return
      this.close()
    }
    document.addEventListener("click", this.outside)
    if (this.toastTarget.textContent.trim()) this.say(this.toastTarget.textContent.trim())
  }

  disconnect() { document.removeEventListener("click", this.outside) }

  // Zoom
  zoomIn() { this.step(1) }
  zoomOut() { this.step(-1) }

  step(by) {
    const at = by > 0 ? STEPS.find((one) => one > this.percent) : [...STEPS].reverse().find((one) => one < this.percent)
    if (!at) return
    this.percent = at
    this.keep()
  }

  // The largest size at which every column shows without scrolling sideways
  fit() {
    if (!this.hasGridTarget) return
    const room = this.scrollTarget.clientWidth - 2
    const full = SIZES.full.first + this.columnsValue * SIZES.full.square
    const small = SIZES.small.first + this.columnsValue * SIZES.small.square
    let percent = Math.floor((room / full) * 100)
    if (percent < SMALL) percent = Math.min(SMALL - 1, Math.floor((room / small) * 48))
    this.percent = Math.max(20, Math.min(100, percent))
    this.keep()
  }

  keep() {
    localStorage.setItem(`casting-table-${this.idValue}-zoom`, this.percent)
    this.draw()
  }

  draw() {
    const small = this.percent < SMALL
    this.element.toggleAttribute("data-compact", small)
    if (this.hasGridTarget) this.gridTarget.style.zoom = small ? this.percent / 48 : this.percent / 100
    if (this.hasZoomTarget) this.zoomTarget.textContent = `${this.percent}%`
    this.close()
  }

  // A square, or a person's spot on a phone
  async open(event) {
    const from = event.currentTarget
    const { showId, personId } = from.dataset
    await this.load(`${this.cellUrlValue}?${new URLSearchParams({ show_id: showId, assignable_type: "Person", assignable_id: personId })}`, from)
  }

  // An empty spot on a phone: choose from the table's people
  async openSpot(event) {
    const from = event.currentTarget
    const { showId, roleId } = from.dataset
    await this.load(`${this.spotUrlValue}?${new URLSearchParams({ show_id: showId, role_id: roleId })}`, from)
  }

  async load(url, from) {
    const response = await fetch(url, { headers: { Accept: "application/json", "X-Requested-With": "XMLHttpRequest" } }).catch(() => null)
    const data = await response?.json().catch(() => null)
    if (!response?.ok || !data?.picker_html) return this.say(data?.error || "That couldn’t be opened. Check your connection and try again.")
    this.pickerTarget.innerHTML = data.picker_html
    this.pickerTarget.hidden = false
    this.shadeTarget.hidden = false
    this.place(from)
  }

  // Beside the square, kept on the screen
  place(from) {
    const panel = this.pickerTarget
    if (window.innerWidth < 768 || !from?.isConnected) return panel.style.removeProperty("left"), panel.style.removeProperty("top")
    const at = from.getBoundingClientRect()
    const width = panel.offsetWidth
    const height = panel.offsetHeight
    let left = at.right + 8
    if (left + width > window.innerWidth - 8) left = at.left - width - 8
    if (left < 8) left = Math.max(8, window.innerWidth - width - 8)
    const top = Math.max(64, Math.min(at.top, window.innerHeight - height - 8))
    panel.style.left = `${left}px`
    panel.style.top = `${top}px`
  }

  close() {
    if (!this.hasPickerTarget) return
    this.pickerTarget.hidden = true
    this.shadeTarget.hidden = true
  }

  // A role or act in an open square: take it or give it up
  async toggle(event) {
    const row = event.currentTarget
    const within = row.closest("[data-picker-show]")
    const body = { show_id: within.dataset.pickerShow, assignable_type: "Person", assignable_id: within.dataset.pickerPerson, role_id: row.dataset.roleId }
    const held = row.dataset.held === "true"
    if (!held && !(await this.onList(row))) return
    await this.change(held ? "unassign" : "assign", body)
  }

  // A person for an empty spot (phone)
  async choose(event) {
    const row = event.currentTarget
    const body = { show_id: row.dataset.showId, assignable_type: "Person", assignable_id: row.dataset.personId, role_id: row.dataset.roleId }
    if (!(await this.onList(row))) return
    if (await this.change("assign", body)) this.close()
  }

  async onList(row) {
    if (row.dataset.eligible !== "false") return true
    return confirmDialog({ title: "Not on the list", message: `${row.dataset.roleName} has a list of who can fill it, and this person is not on it. Cast them anyway?`, confirmText: "Cast anyway" })
  }

  async change(what, body, { remember = true } = {}) {
    const ok = await this.send(what, body)
    if (ok && remember) {
      this.done.push({ what, body })
      this.undone = []
    }
    this.buttons()
    return ok
  }

  async undo() {
    const last = this.done.pop()
    if (!last) return
    if (await this.send(last.what === "assign" ? "unassign" : "assign", last.body, { force: true })) this.undone.push(last)
    else this.done.push(last)
    this.buttons()
  }

  async redo() {
    const next = this.undone.pop()
    if (!next) return
    if (await this.send(next.what, next.body, { force: true })) this.done.push(next)
    else this.undone.push(next)
    this.buttons()
  }

  buttons() {
    if (this.hasUndoTarget) this.undoTarget.querySelector("button").disabled = this.done.length === 0
    if (this.hasRedoTarget) this.redoTarget.querySelector("button").disabled = this.undone.length === 0
  }

  key(event) {
    if (event.key === "Escape") return this.close()
    if (!(event.metaKey || event.ctrlKey) || event.target.closest("input, textarea, [contenteditable]")) return
    const letter = event.key.toLowerCase()
    if (letter !== "z" && letter !== "y") return
    event.preventDefault()
    if (letter === "y" || event.shiftKey) this.redo()
    else this.undo()
  }

  async send(what, body, { force = false } = {}) {
    this.saved("Saving")
    const response = await fetch(what === "assign" ? this.assignUrlValue : this.unassignUrlValue, {
      method: what === "assign" ? "POST" : "DELETE",
      headers: { "Content-Type": "application/json", Accept: "application/json", "X-Requested-With": "XMLHttpRequest", "X-CSRF-Token": document.querySelector("[name='csrf-token']")?.content },
      body: JSON.stringify({ ...body, force: force ? "true" : undefined })
    }).catch(() => null)
    const data = await response?.json().catch(() => null)
    if (response?.status === 409 && data?.conflicts && !force) {
      const message = `${data.conflicts.map((one) => one.message).join(" ")} Cast them anyway?`
      this.saved("Saved")
      if (!(await confirmDialog({ title: "Already busy then", message, confirmText: "Cast anyway" }))) return false
      return this.send(what, body, { force: true })
    }
    if (!response?.ok || !data) {
      this.saved("Not saved")
      this.say(data?.error || "That didn’t save. Check your connection and try again.")
      return false
    }
    this.apply(data)
    this.saved("Saved")
    return true
  }

  apply(data) {
    this.element.querySelectorAll(`[data-square="${data.show_id}-${data.person_id}"]`).forEach((square) => { square.outerHTML = data.square_html })
    const open = this.pickerTarget.querySelector(`[data-picker-show="${data.show_id}"][data-picker-person="${data.person_id}"]`)
    if (open) this.pickerTarget.innerHTML = data.picker_html
    this.element.querySelectorAll(`[data-head="${data.show_id}"]`).forEach((head) => {
      head.textContent = head.closest("[data-casting-table-target='chip']") ? data.head : data.head
      head.classList.toggle("text-green-700", data.full)
      head.classList.toggle("font-semibold", data.full && !head.closest("button"))
      head.classList.toggle("text-gray-600", !data.full)
    })
    this.element.querySelectorAll(`[data-times="${data.person_id}"]`).forEach((times) => {
      times.textContent = data.times
      times.classList.toggle("text-pink-600", data.times > 0)
      times.classList.toggle("text-gray-600", data.times === 0)
    })
    this.tallyTargets.forEach((tally) => { tally.textContent = data.tally })
    this.dateTargets.filter((one) => one.dataset.showId === String(data.show_id)).forEach((one) => { one.innerHTML = data.date_html })
    if (this.hasChecksTarget) {
      this.checksTarget.hidden = data.checks === 0
      this.checksCountTarget.textContent = data.checks
      this.checksWordTarget.textContent = data.checks === 1 ? "thing" : "things"
    }
    if (this.hasChecksListTarget) this.checksListTarget.innerHTML = data.checks_html
  }

  // From "things to check": show that square and open it
  goTo(event) {
    const { showId, personId } = event.currentTarget.dataset
    const square = this.element.querySelector(`[data-square="${showId}-${personId}"]`)
    if (!square || square.offsetParent === null) return
    square.scrollIntoView({ block: "center", inline: "center" })
    setTimeout(() => square.click(), 150)
  }

  // Phone: one date at a time
  pickDate(event) {
    const id = event.currentTarget.dataset.showId
    this.chipTargets.forEach((chip) => chip.setAttribute("aria-pressed", chip.dataset.showId === id))
    this.dateTargets.forEach((date) => { date.hidden = date.dataset.showId !== id })
  }

  // Someone from the whole organization, added to the table
  picked(event) {
    if (event.detail?.picker !== "table-picker" || !this.hasAddFormTarget) return
    this.addFormTarget.querySelector("[name='memberable_id']").value = event.detail.id
    this.addFormTarget.requestSubmit()
  }

  saved(words) {
    if (!this.hasSavedTarget) return
    this.savedTarget.textContent = words
    this.savedTarget.classList.toggle("text-amber-700", words === "Not saved")
  }

  say(words) {
    this.toastTarget.textContent = words
    this.toastTarget.hidden = false
    clearTimeout(this.quiet)
    this.quiet = setTimeout(() => { this.toastTarget.hidden = true }, 7000)
  }
}
