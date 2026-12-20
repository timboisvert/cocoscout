import { Controller } from "@hotwired/stimulus"

// A production's running order, or its roles, edited where it stands. Every
// change is sent as it's made, one at a time and in the order they were made,
// and the server's answer is the order drawn again. Whatever is still being
// typed when that arrives stays typed, with the cursor where it was.
//
// On a date's cast page (board: true) the running order is the casting board
// itself: after each change this says "changed", and the board draws itself
// again (casting_board_controller#refresh). Rows are [data-order-role], one
// for each act or role, however many spots it has.
export default class extends Controller {
  static targets = ["order", "window", "addWindow", "failed"]
  static values = { orderUrl: String, createUrl: String, newUrl: String, board: Boolean }

  connect() { this.queue = Promise.resolve() }

  // A name or how many, when it's left.
  change(event) {
    const field = event.currentTarget
    if (field.value.trim() === field.defaultValue || field.dataset.sent === field.value) return
    if (!field.value.trim()) { field.value = field.defaultValue; return }
    field.dataset.sent = field.value
    this.send(this.rowUrl(field), "PATCH", { [field.name]: field.value.trim() }, field)
  }

  // When a spot goes on. An emptied time is saved as no time.
  changeTime(event) {
    const field = event.currentTarget
    if (field.value === field.defaultValue) return
    this.send(this.rowUrl(field), "PATCH", { [field.name]: field.value }, field)
  }

  leave(event) { event.currentTarget.blur() }

  // From a segment's own Add, it goes into that segment.
  addIntermission(event) {
    const fields = { "role[name]": "Intermission", "role[category]": "break" }
    if (event?.params?.segment) fields["role[order_segment_id]"] = event.params.segment
    this.send(this.createUrlValue, "POST", fields)
  }

  // A menu item that changes the order with nothing to fill in: the answer is the order drawn again.
  post(event) { this.send(event.params.url, event.params.method, {}) }

  // The Add a show window, opened from a segment's Add.
  showInto(event) { const field = document.getElementById("guest-show-segment"); if (field) field.value = event.params.segment || "" }

  addLike(event) {
    const fields = { like: this.row(event.currentTarget).dataset.orderRole }
    if (event.params.cast) fields.with_cast = "1"
    this.send(this.createUrlValue, "POST", fields)
  }
  // An act moved to another segment of the order: it goes to that segment's end.
  moveTo(event) { this.send(this.rowUrl(event.currentTarget), "PATCH", { "role[order_segment_id]": event.params.segment }) }
  changeKind(event) { this.send(this.rowUrl(event.currentTarget), "PATCH", { "role[category]": event.params.kind }) }

  reorder(event) {
    event.preventDefault()
    const body = new FormData()
    // A row is in the segment whose heading it stands under.
    let segment = null
    this.orderTarget.querySelectorAll("[data-order-role], [data-segment][data-drop-only]").forEach(row => {
      const id = row.dataset.orderRole
      if (!id) return segment = row.dataset.segment
      body.append("role_ids[]", id)
      if (segment) body.append(`segments[${id}]`, segment)
    })
    this.send(this.orderUrlValue, "POST", body)
  }

  // One role's window: its name, and who can fill it.
  async open(event) {
    const { url, title } = event.params
    document.getElementById("role-sheet-title").textContent = title
    document.getElementById("role-sheet").classList.remove("hidden")
    await this.load(this.windowTarget, url)
  }

  // --- adding: an act or a show role, then everything about it ---

  // From the Add menu the kind is already chosen (an act or a show role),
  // so the window opens on its details.
  async openAdd(event) {
    const kind = event?.params?.kind
    const into = event?.params?.segment
    this.showStep("kind", "Add to the running order")
    document.getElementById("add-role-sheet").classList.remove("hidden")
    await this.loadAdd()
    if (this.addForm && !this.addStep("kind")) this.showStep("details", "Add a role")
    else if (kind) this.addWindowTarget.querySelector(`[data-role-editor-kind-param='${kind}']`)?.click()
    const segment = document.getElementById("add_role_segment")
    if (segment && into) segment.value = into
  }

  chooseKind({ params }) {
    document.getElementById("add_role_kind").value = params.kind
    document.getElementById("add_role_name").placeholder = params.example
    this.addWindowTarget.querySelector("[data-add-quantity]").hidden = params.kind !== "show_role"
    // A show role covers the whole show unless a segment is chosen; an act is always in one.
    const segment = document.getElementById("add_role_segment")
    if (segment) {
      segment.options[0].hidden = segment.options[0].disabled = params.kind !== "show_role"
      segment.value = params.kind === "show_role" ? "" : segment.dataset.last
    }
    this.showStep("details", params.title)
  }

  // What's been answered so far is kept.
  backToKind() { this.showStep("kind", "Add to the running order") }

  addAnother() {
    this.another = true
    this.addForm.requestSubmit()
    this.another = false
  }

  async add(event) {
    event.preventDefault()
    if (this.adding) return
    this.adding = true
    const another = this.another
    const form = event.target
    const name = document.getElementById("add_role_name").value.trim()
    const kind = document.getElementById("add_role_kind")?.value
    const words = await this.ask(form.action, "POST", new FormData(form))
    this.adding = false
    if (words) return this.showFailed(form, words)
    if (!another) return document.getElementById("add-role-sheet").classList.add("hidden")

    await this.loadAdd()
    if (!this.addForm) return
    if (kind) this.addWindowTarget.querySelector(`[data-role-editor-kind-param='${kind}']`).click()
    else this.showStep("details", "Add a role")
    this.addForm.querySelector("[data-added]").textContent = `${name} was added.`
  }

  get addForm() { return document.getElementById("add-role-form") }
  addStep(name) { return this.addWindowTarget.querySelector(`[data-add-step='${name}']`) }
  loadAdd() { return this.load(this.addWindowTarget, this.newUrlValue) }

  showStep(name, title) {
    const sheet = document.getElementById("add-role-sheet")
    document.getElementById("add-role-sheet-title").textContent = title
    sheet.querySelectorAll("[data-add-step]").forEach(step => { step.hidden = step.dataset.addStep !== name })
    sheet.querySelectorAll("[data-add-for]").forEach(buttons => { buttons.hidden = buttons.dataset.addFor !== name })
    if (name === "details") document.getElementById("add_role_name").focus()
  }

  // One window is filled at a time, so no two on the page share their ids.
  async load(target, url) {
    [this.windowTarget, this.addWindowTarget].forEach(other => { if (other !== target) other.replaceChildren() })
    target.innerHTML = '<p class="py-10 text-center text-sm text-gray-500">Loading…</p>'
    await this.queue
    try {
      const response = await fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } })
      if (!response.ok) throw new Error(response.status)
      target.innerHTML = await response.text()
    } catch {
      target.innerHTML = '<p class="py-10 text-center text-sm text-gray-700">This couldn’t be opened. Check your connection and try again.</p>'
    }
  }

  showFailed(form, words) {
    const failed = form.querySelector("[data-failed]")
    failed.textContent = words
    failed.scrollIntoView({ block: "nearest" })
  }

  // What was wrong goes away as soon as the answer is being changed.
  clearFailed(event) { event.currentTarget.querySelectorAll("[data-failed], [data-added]").forEach(words => { words.textContent = "" }) }

  async save(event) {
    event.preventDefault()
    const form = event.target
    const words = await this.ask(form.action, "POST", new FormData(form))
    if (words) this.showFailed(form, words)
    else document.getElementById("role-sheet").classList.add("hidden")
  }

  // --- sending and drawing ---

  row(element) { return element.closest("[data-order-role]") }
  rowUrl(element) { return this.row(element).dataset.url }

  send(url, method, fields, field = null, undo = null) {
    this.queue = this.queue.then(async () => {
      const words = await this.ask(url, method, fields)
      if (this.hasFailedTarget) this.failedTarget.textContent = words || ""
      if (!words) return
      if (field) delete field.dataset.sent
      undo?.()
    })
  }

  // Returns what went wrong, in words, or nothing.
  async ask(url, method, fields) {
    let body = fields
    if (!(fields instanceof FormData)) {
      body = new FormData()
      Object.entries(fields).forEach(([name, value]) => body.append(name, value))
    }
    if (method !== "POST") body.append("_method", method.toLowerCase())
    const headers = { Accept: "text/html", "X-Requested-With": "XMLHttpRequest", "X-CSRF-Token": document.querySelector("[name='csrf-token']")?.content }
    const response = await fetch(url, { method: "POST", body, headers, keepalive: true }).catch(() => null)
    if (response?.ok && !response.redirected) {
      if (this.boardValue) this.dispatch("changed")
      else this.draw(await response.text())
      return ""
    }
    const data = response?.status === 422 ? await response.json().catch(() => null) : null
    return data?.error || "This couldn’t be saved. Check your connection and try again."
  }

  draw(html) {
    const typing = [...this.orderTarget.querySelectorAll("input[id]")].filter(input => input.value !== input.defaultValue && input.dataset.sent !== input.value)
                                                                       .map(input => [input.id, input.value])
    const active = this.orderTarget.contains(document.activeElement) ? document.activeElement : null
    const cursor = active?.id && active.type === "text" ? [active.selectionStart, active.selectionEnd] : null
    // Taking a field off the page leaves it, and leaving a field saves it.
    this.orderTarget.querySelectorAll("input[id]").forEach(input => { input.dataset.sent = input.value })
    this.orderTarget.innerHTML = html
    typing.forEach(([id, value]) => { const input = document.getElementById(id); if (input) input.value = value })
    const back = active?.id && document.getElementById(active.id)
    if (back) {
      back.focus({ preventScroll: true })
      if (cursor) back.setSelectionRange(...cursor)
    }
  }
}
