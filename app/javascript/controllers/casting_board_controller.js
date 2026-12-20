import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// The casting board. Press a spot and it's being chosen for: the other spots
// fade back, and the people who can fill it show beside the board (over it,
// on a phone). Press a name there to read about them. Every change is sent as
// it's made, and the server's answer is the board drawn again.
export default class extends Controller {
  static targets = ["bar", "rows", "foot", "notify", "failed", "left", "card", "picker", "choosing", "filters", "people", "idle", "idleOpen", "idleDone", "idleEmpty", "start", "note", "moves", "task"]
  static values = { chooseUrl: String, personUrl: String, showsUrl: String, assignUrl: String, guestUrl: String, replaceUrl: String, moveUrl: String, removeUrl: String, boardUrl: String }

  disconnect() { this.untip() }

  connect() {
    this.spot = null
    this.drawIdle()
  }

  // --- the spot being chosen for ---

  choose(event) { this.chooseFor(this.spotOf(event.currentTarget)) }
  start() {
    const first = this.openSpots[0]
    if (!first) return
    // A spot kept for a show opens the shows that can go in it.
    if (first.matches("[data-guest-show]")) first.querySelector("[data-choose-show]").click()
    else this.chooseFor(first)
  }
  chooseGuest(event) { this.chooseFor(this.spotOf(event.currentTarget)); this.openGuest() }

  async chooseFor(row) {
    if (!row) return
    this.closeCard()
    this.spot = { role: row.dataset.roleId, assignment: row.dataset.assignmentId, label: row.dataset.label }
    this.mark(row)
    this.pickerTarget.dataset.open = ""
    this.idleTarget.hidden = true
    this.choosingTarget.hidden = false
    const html = await this.load("choosing", `${this.chooseUrlValue}?${this.spotQuery()}`)
    if (html === null) return
    this.choosingTarget.innerHTML = html
    // On a phone the list covers what was pressed
    if (!this.wide) this.choosingTarget.querySelector("h2")?.focus({ preventScroll: true })
  }

  stop() {
    const row = this.markedRow
    this.spot = null
    this.reading = {}
    this.closeCard()
    this.mark(null)
    delete this.pickerTarget.dataset.open
    this.choosingTarget.hidden = true
    this.choosingTarget.replaceChildren()
    this.idleTarget.hidden = false
    this.drawIdle()
    row?.querySelector("[data-action*='casting-board#']")?.focus({ preventScroll: true })
  }

  mark(row) {
    this.rowsTarget.querySelectorAll("[data-chosen]").forEach(other => delete other.dataset.chosen)
    this.rowsTarget.toggleAttribute("data-choosing", Boolean(row))
    if (row) row.dataset.chosen = ""
  }

  get markedRow() { return this.rowsTarget.querySelector("[data-chosen]") }
  // Empty spots in the order's order, a spot kept for a show that has none
  // chosen among them.
  get openSpots() {
    return [...this.rowsTarget.querySelectorAll("[data-spot], [data-guest-show]")]
      .filter(row => row.matches("[data-guest-show]") ? row.querySelector("[data-choose-show]") : !row.dataset.assignmentId)
  }
  get wide() { return window.matchMedia("(min-width: 1024px)").matches }
  spotOf(element) { return element.closest("[data-spot]") }

  spotQuery(more = {}) {
    const query = new URLSearchParams({ role_id: this.spot.role, ...more })
    if (this.spot.assignment) query.set("assignment_id", this.spot.assignment)
    return query
  }

  drawIdle() {
    if (!this.hasIdleOpenTarget) return
    const first = this.openSpots[0]
    const empty = !this.rowsTarget.querySelector("[data-spot], [data-guest-show]")
    this.idleOpenTarget.hidden = !first
    this.idleDoneTarget.hidden = Boolean(first) || empty
    if (this.hasIdleEmptyTarget) this.idleEmptyTarget.hidden = !empty
    const words = this.startTarget.querySelector("button span") || this.startTarget.querySelector("button")
    if (first) words.textContent = `Start with ${first.dataset.label}`
  }

  // --- the list: its filters and its search ---

  filter(event) {
    clearTimeout(this.waiting)
    if (event.type === "input" && event.target.type !== "search") return
    this.waiting = setTimeout(() => this.search(), event.type === "input" ? 250 : 0)
  }

  async search() {
    clearTimeout(this.waiting)
    if (!this.spot || !this.hasFiltersTarget) return
    const form = new FormData(this.filtersTarget)
    const html = await this.load("people", `${this.chooseUrlValue}?${this.spotQuery({ ...Object.fromEntries(form), only: "people" })}`)
    if (html === null) return
    this.peopleTarget.innerHTML = html
    this.peopleTarget.scrollTop = 0
    this.markPerson()
  }

  everyone() {
    this.filtersTarget.elements.from.value = "contacts"
    this.filtersTarget.elements.does.value = ""
    this.filtersTarget.querySelector("input[type=checkbox][name=available]").checked = false
    this.search()
  }

  // --- one person's card ---

  // From the list, or from someone already cast
  // A spot kept for a show: the shows that can go in it, in the right
  // column, the way the people who can fill a spot are.
  async chooseShow(event) {
    const row = event.currentTarget.closest("[data-guest-show]")
    this.closeCard()
    this.spot = { role: event.params.slot, label: row.dataset.label }
    this.mark(row)
    this.pickerTarget.dataset.open = ""
    this.idleTarget.hidden = true
    this.choosingTarget.hidden = false
    const html = await this.load("choosing", `${this.showsUrlValue}?slot=${event.params.slot}`)
    if (html === null) return
    this.choosingTarget.innerHTML = html
    if (!this.wide) this.choosingTarget.querySelector("h2")?.focus({ preventScroll: true })
  }

  // From a row's menu: their box, opened at the call time.
  async setCall(event) {
    await this.read(event)
    const field = this.cardTarget.querySelector("[data-card-call] input[type=time]")
    if (!field) return
    field.scrollIntoView({ block: "center" })
    field.focus({ preventScroll: true })
  }

  async read(event) {
    const row = event.currentTarget.closest("[data-person-id]")
    const person = row.dataset.personId
    const role = row.dataset.roleId || this.spot.role
    // Reading about someone who's cast isn't choosing
    if (row.dataset.roleId && this.spot) this.stop()
    const html = await this.load("card", `${this.personUrlValue.replace(/0$/, person)}?role_id=${role}`)
    if (html === null) return
    this.person = person
    this.cardRole = role
    this.cardTarget.innerHTML = html
    this.cardTarget.hidden = false
    if (this.wide) this.leftTarget.hidden = true
    this.markPerson()
    this.cardTarget.querySelector("h2").focus({ preventScroll: true })
    if (this.wide && this.cardTarget.getBoundingClientRect().top < 0) this.cardTarget.scrollIntoView({ block: "start" })
  }

  closeCard() {
    this.untip()
    if (this.cardTarget.hidden) return
    this.reading = { ...this.reading, card: null }
    this.cardTarget.hidden = true
    this.cardTarget.replaceChildren()
    this.leftTarget.hidden = false
    this.person = null
    this.markPerson()
  }

  // Back to choosing for the same spot
  notThisPerson() {
    const person = this.person
    this.closeCard()
    if (this.hasPeopleTarget) this.peopleTarget.querySelector(`[data-person-id='${person}'] button`)?.focus({ preventScroll: true })
  }

  replaceFromCard({ params }) { this.chooseFor(this.rowOf(params.assignment)) }
  removeFromCard({ params }) { this.removeAssignment(params.assignment) }
  rowOf(assignment) { return this.rowsTarget.querySelector(`[data-assignment-id='${assignment}']`) }

  markPerson() {
    if (!this.hasPeopleTarget) return
    this.peopleTarget.querySelectorAll("[data-choice]").forEach(row => row.toggleAttribute("data-chosen", row.dataset.personId === String(this.person)))
  }

  // "What they do", saved from its window: the card is drawn again where it
  // is, and so is the list, which may be narrowed by what people do.
  async saveLabels(event) {
    const form = event.target
    if (form.id !== "labels-form" || !form.action.includes("/people/")) return
    event.preventDefault()
    const person = this.person
    const role = this.cardRole
    const response = await this.send(form.action, new FormData(form))
    if (!response?.ok) return this.fail("This couldn’t be saved. Check your connection and try again.")
    document.getElementById("labels-sheet").classList.add("hidden")
    if (person && this.person === person) {
      const html = await this.load("card", `${this.personUrlValue.replace(/0$/, person)}?role_id=${role}`)
      if (html !== null && this.person === person) this.cardTarget.innerHTML = html
    }
    this.search()
  }

  editNote() { this.showNote(true); this.noteTarget.querySelector("textarea").focus() }
  cancelNote() { this.noteTarget.querySelector("form").reset(); this.showNote(false) }
  showNote(editing) {
    this.noteTarget.querySelector("[data-note-read]").hidden = editing
    this.noteTarget.querySelector("[data-note-edit]").hidden = !editing
  }

  async saveNote(event) {
    const response = await this.send(event.target.action, new FormData(event.target), "PATCH")
    if (response?.ok) this.noteTarget.innerHTML = await response.text()
    else this.fail("The note couldn’t be saved. Check your connection and try again.")
  }

  // --- casting, moving, and taking out ---

  cast({ params }) {
    if (!this.spot) return
    const fields = this.spot.assignment ? { assignment_id: this.spot.assignment, new_person_id: params.person } : { role_id: this.spot.role, person_id: params.person }
    return this.change(this.spot.assignment ? this.replaceUrlValue : this.assignUrlValue, fields, { next: true })
  }

  openGuest() {
    const form = document.getElementById("guest-form")
    form.reset()
    form.querySelector("[data-failed]").textContent = ""
    document.getElementById("guest-sheet-title").textContent = `Add a guest for ${this.spot.label}`
    document.getElementById("guest-sheet").classList.remove("hidden")
    form.elements.guest_name.focus()
  }

  async castGuest(event) {
    const fields = { role_id: this.spot.role, ...Object.fromEntries(new FormData(event.target)) }
    if (this.spot.assignment) fields.replacing = this.spot.assignment
    const failed = event.target.querySelector("[data-failed]")
    await this.change(this.guestUrlValue, fields, { next: true, failed, done: () => document.getElementById("guest-sheet").classList.add("hidden") })
  }

  remove(event) {
    const row = this.spotOf(event.currentTarget)
    this.removeAssignment(row.dataset.assignmentId)
  }

  removeAssignment(assignment) {
    this.closeCard()
    return this.change(this.removeUrlValue, { assignment_id: assignment })
  }

  openCantMakeIt(event) {
    const row = this.spotOf(event.currentTarget)
    const form = document.getElementById("cant-make-it-form")
    this.absent = row.dataset.assignmentId
    form.elements.role_id.value = row.dataset.roleId
    form.elements.assignable_id.value = row.dataset.personId
    form.querySelector("[data-who]").textContent = row.dataset.name
    form.querySelector("[data-what]").textContent = row.dataset.label
    document.getElementById("cant-make-it-sheet").classList.remove("hidden")
  }

  removeAbsent() {
    document.getElementById("cant-make-it-sheet").classList.add("hidden")
    this.removeAssignment(this.absent)
  }

  // Every other act or role on the date, with who would trade for it
  openMove(event) {
    const row = this.spotOf(event.currentTarget)
    const roles = new Map()
    this.rowsTarget.querySelectorAll("[data-spot]").forEach(spot => {
      if (spot.dataset.roleId !== row.dataset.roleId) roles.set(spot.dataset.roleId, [...(roles.get(spot.dataset.roleId) || []), spot])
    })
    this.movesTarget.replaceChildren()
    roles.forEach((spots, role) => {
      const open = spots.some(spot => !spot.dataset.assignmentId)
      if (!open && spots.length > 1) return
      // Nobody holds one act or role twice, so neither side of a trade can
      const mine = row.dataset.personId
      if (mine && spots.some(spot => spot.dataset.personId === mine)) return
      const theirs = !open && spots[0].dataset.personId
      if (theirs && this.rowsTarget.querySelector(`[data-spot][data-role-id='${row.dataset.roleId}'][data-person-id='${theirs}']`)) return
      const button = document.createElement("button")
      button.type = "button"
      button.className = "block w-full cursor-pointer px-4 py-3 text-left hover:bg-gray-50 first:rounded-t-xl last:rounded-b-xl"
      const name = document.createElement("span")
      name.className = "block text-[15px] font-medium text-gray-900"
      name.textContent = spots[0].dataset.label
      const who = document.createElement("span")
      who.className = "block text-sm text-gray-600"
      who.textContent = open ? "This has an open spot" : `Trade with ${spots[0].dataset.name}`
      button.append(name, who)
      button.addEventListener("click", () => {
        document.getElementById("move-sheet").classList.add("hidden")
        this.change(this.moveUrlValue, { assignment_id: row.dataset.assignmentId, role_id: role })
      })
      this.movesTarget.append(button)
    })
    if (!this.movesTarget.children.length) {
      const none = document.createElement("p")
      none.className = "px-4 py-3 text-[15px] text-gray-600"
      none.textContent = "There is nothing to move them to on this date."
      this.movesTarget.append(none)
    }
    document.getElementById("move-sheet-title").textContent = `Move ${row.dataset.name}`
    document.getElementById("move-sheet").classList.remove("hidden")
  }

  // Sends one change. The server points out someone who isn't on the list or
  // is busy, and sends back words; a yes sends it again.
  async change(url, fields, { next = false, failed = null, done = null } = {}) {
    if (this.changing) return
    this.changing = true
    this.fail("")
    try {
      const response = await this.send(url, fields)
      const data = await response?.json().catch(() => null)
      if (response?.ok && data) {
        done?.()
        return this.draw(data, next)
      }
      const warning = data?.not_on_list ? { title: "Not on the list", message: data.error, yes: { force: "1" } }
        : data?.conflict ? { title: `${data.member_name} may not be free`, message: data.conflicts.map(conflict => conflict.message).join(" "), yes: { allow_conflicts: "1" } } : null
      if (!warning) return this.fail(data?.error || "This couldn’t be saved. Check your connection and try again.", failed)
      this.changing = false
      if (await confirmDialog({ title: warning.title, message: warning.message, confirmText: "Cast them anyway" })) {
        return await this.change(url, { ...fields, ...warning.yes }, { next, failed, done })
      }
    } finally {
      this.changing = false
    }
  }

  draw(data, next) {
    const was = this.spot
    this.barTarget.innerHTML = data.bar_html
    if (this.hasTaskTarget && data.task_html !== undefined) this.taskTarget.innerHTML = data.task_html
    this.rowsTarget.innerHTML = data.roles_html
    this.footTarget.innerHTML = data.foot_html
    this.notifyTarget.innerHTML = data.notify_modal_html
    this.drawIdle()
    if (!was) return

    const rows = [...this.rowsTarget.querySelectorAll("[data-spot]")]
    if (!next) {
      // Something else changed: the spot being chosen for stays chosen, if it's still there
      const same = rows.find(row => row.dataset.roleId === was.role && row.dataset.assignmentId === was.assignment)
      return same ? this.chooseFor(same) : this.stop()
    }
    // Cast: on to the next empty spot, or back to the top. A phone goes back
    // to the board, and so does changing who has one spot.
    const at = rows.findLastIndex(row => row.dataset.roleId === was.role)
    const open = rows.filter(row => !row.dataset.assignmentId)
    const following = open.find(row => row.dataset.roleId === was.role) || open.find(row => rows.indexOf(row) > at) || open[0]
    if (was.assignment || !this.wide || !following) return this.stop()
    this.chooseFor(following)
    following.scrollIntoView({ block: "nearest" })
  }

  // The running order was changed on the board (role_editor_controller): the
  // board is drawn again as it is now.
  async refresh() {
    const response = await fetch(this.boardUrlValue, { headers: { Accept: "application/json", "X-Requested-With": "XMLHttpRequest" } }).catch(() => null)
    const data = response?.ok ? await response.json().catch(() => null) : null
    if (!data) return this.fail("The board couldn’t be drawn again. Reload the page to see the change.")
    this.draw(data, false)
  }

  // --- a person dragged onto another spot: they move there, or trade ---

  // Only a press outside the grip (which moves the whole act) starts it.
  armDrag(event) {
    const row = event.currentTarget
    if (event.button !== 0 || event.target.closest(".role-grip, [data-controller~='action-menu'], [role='menu']")) return
    row.setAttribute("draggable", "true")
    document.addEventListener("mouseup", () => row.removeAttribute("draggable"), { once: true })
  }

  dragPerson(event) {
    const row = event.currentTarget
    if (event.target !== row) return
    event.stopPropagation()
    this.dragging = { assignment: row.dataset.assignmentId, role: row.dataset.roleId, name: row.dataset.name }
    event.dataTransfer.effectAllowed = "move"
    event.dataTransfer.setData("text/plain", row.dataset.name || "")
    setTimeout(() => row.classList.add("opacity-40"), 0)
  }

  dragEnd(event) {
    event.currentTarget.removeAttribute("draggable")
    event.currentTarget.classList.remove("opacity-40")
    this.rowsTarget.querySelectorAll("[data-drop]").forEach(row => delete row.dataset.drop)
    this.dragging = null
  }

  dragOver(event) {
    const row = event.currentTarget
    if (!this.dragging || row.dataset.roleId === this.dragging.role) return
    event.preventDefault()
    event.stopPropagation()
    event.dataTransfer.dropEffect = "move"
    if (row.hasAttribute("data-drop")) return
    this.rowsTarget.querySelectorAll("[data-drop]").forEach(other => delete other.dataset.drop)
    row.dataset.drop = ""
    const words = row.querySelector("[data-drop-words]")
    if (words) words.textContent = row.dataset.assignmentId ? `Trade with ${this.dragging.name}` : `Move ${this.dragging.name} here`
  }

  dragLeave(event) {
    if (!event.currentTarget.contains(event.relatedTarget)) delete event.currentTarget.dataset.drop
  }

  dropPerson(event) {
    const row = event.currentTarget
    if (!this.dragging || row.dataset.roleId === this.dragging.role) return
    event.preventDefault()
    event.stopPropagation()
    delete row.dataset.drop
    const { assignment } = this.dragging
    this.dragging = null
    this.change(this.moveUrlValue, { assignment_id: assignment, role_id: row.dataset.roleId })
  }

  // --- someone's recent performances ---

  // The dates under the line of time
  toggleRecent(event) {
    const button = event.currentTarget
    const dates = document.getElementById("recent-dates")
    dates.hidden = !dates.hidden
    button.setAttribute("aria-expanded", String(!dates.hidden))
    button.setAttribute("aria-label", dates.hidden ? "Show the dates" : "Hide the dates")
  }

  // "Only <this production>": the other productions' dots and dates go
  onlyThisProduction(event) {
    const recent = event.target.closest("[data-recent]")
    recent.toggleAttribute("data-only", event.target.checked)
    const none = recent.querySelector("[data-none-here]")
    if (none) none.hidden = !event.target.checked || Boolean(recent.querySelector("li:not([data-other])"))
  }


  tip(event) {
    const dot = event.target.closest?.("[data-tip]")
    if (!dot) return
    this.untip()
    const tip = this.tipElement = document.createElement("div")
    tip.setAttribute("role", "tooltip")
    tip.className = "pointer-events-none fixed z-[80] max-w-64 rounded-lg bg-gray-900 px-3 py-2 text-sm text-white shadow-lg"
    tip.textContent = dot.dataset.tip
    document.body.append(tip)
    const at = dot.getBoundingClientRect()
    const left = Math.min(Math.max(8, at.left + at.width / 2 - tip.offsetWidth / 2), window.innerWidth - tip.offsetWidth - 8)
    const above = at.top - tip.offsetHeight - 8
    tip.style.left = `${left}px`
    tip.style.top = `${above < 8 ? at.bottom + 8 : above}px`
  }

  untip() {
    this.tipElement?.remove()
    this.tipElement = null
  }

  // --- closing ---

  backdrop(event) {
    if (event.target !== event.currentTarget || this.wide) return
    event.currentTarget === this.cardTarget ? this.closeCard() : this.stop()
  }

  // A window or a menu on top closes by itself first
  escape() {
    if (document.querySelector("[data-sheet]:not(.hidden), [data-confirm-panel], [role='menu']:not(.hidden)")) return
    if (!this.cardTarget.hidden) this.closeCard()
    else if (this.spot) this.stop()
  }

  // --- talking to the server ---

  // Reads one piece of the page. Only the latest of each kind counts.
  async load(kind, url) {
    this.reading ||= {}
    const mine = this.reading[kind] = {}
    const response = await fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } }).catch(() => null)
    const html = response?.ok && !response.redirected ? await response.text() : null
    if (this.reading[kind] !== mine) return null
    if (html === null) this.fail("This couldn’t be opened. Check your connection and try again.")
    return html
  }

  send(url, fields, method = "POST") {
    let body = fields
    if (!(fields instanceof FormData)) {
      body = new FormData()
      Object.entries(fields).forEach(([name, value]) => body.append(name, value))
    }
    const headers = { Accept: "application/json, text/html", "X-Requested-With": "XMLHttpRequest", "X-CSRF-Token": document.querySelector("[name='csrf-token']")?.content }
    return fetch(url, { method, body, headers }).catch(() => null)
  }

  fail(words, place = null) {
    (place || this.failedTarget).textContent = words
    if (words) (place || this.failedTarget).scrollIntoView({ block: "nearest" })
  }
}
