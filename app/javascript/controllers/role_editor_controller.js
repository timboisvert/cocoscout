import { Controller } from "@hotwired/stimulus"

// A production's running order, or its roles, edited where it stands. Every
// change is sent as it's made, one at a time and in the order they were made,
// and the server's answer is the order drawn again. Whatever is still being
// typed when that arrives stays typed, with the cursor where it was.
export default class extends Controller {
  static targets = ["order", "window", "failed", "add", "showRoleHint"]
  static values = { orderUrl: String, createUrl: String }

  connect() { this.queue = Promise.resolve() }

  // A name or how many, when it's left.
  change(event) {
    const field = event.currentTarget
    if (field.value.trim() === field.defaultValue || field.dataset.sent === field.value) return
    if (!field.value.trim()) { field.value = field.defaultValue; return }
    field.dataset.sent = field.value
    this.send(this.rowUrl(field), "PATCH", { [field.name]: field.value.trim() }, field)
  }

  leave(event) { event.currentTarget.blur() }

  add(event) {
    event.preventDefault()
    const name = this.addTarget.value.trim()
    if (!name) return
    const body = { "role[name]": name }
    if (this.showRole) body["role[category]"] = "show_role"
    this.addTarget.value = ""
    this.showRole = false
    this.send(this.createUrlValue, "POST", body, null, () => { if (!this.addTarget.value) this.addTarget.value = name })
  }

  addIntermission() { this.send(this.createUrlValue, "POST", { "role[name]": "Intermission", "role[category]": "break" }) }

  nameShowRole() {
    this.showRole = true
    this.addTarget.placeholder = "Add a show role"
    this.showRoleHintTarget.classList.remove("hidden")
    this.addTarget.focus()
  }

  addLike(event) { this.send(this.createUrlValue, "POST", { like: this.row(event.currentTarget).dataset.roleId }) }
  changeKind(event) { this.send(this.rowUrl(event.currentTarget), "PATCH", { "role[category]": event.params.kind }) }

  reorder(event) {
    event.preventDefault()
    const body = new FormData()
    this.orderTarget.querySelectorAll("[data-role-id]").forEach(row => body.append("role_ids[]", row.dataset.roleId))
    this.send(this.orderUrlValue, "POST", body)
  }

  // One role's window: its name, and who can fill it.
  async open(event) {
    const { url, title } = event.params
    document.getElementById("role-sheet-title").textContent = title
    this.windowTarget.innerHTML = '<p class="py-10 text-center text-sm text-gray-500">Loading…</p>'
    document.getElementById("role-sheet").classList.remove("hidden")
    await this.queue
    try {
      const response = await fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } })
      if (!response.ok) throw new Error(response.status)
      this.windowTarget.innerHTML = await response.text()
    } catch {
      this.windowTarget.innerHTML = '<p class="py-10 text-center text-sm text-gray-700">This couldn’t be opened. Check your connection and try again.</p>'
    }
  }

  // What was wrong goes away as soon as the answer is being changed.
  clearFailed(event) { event.currentTarget.querySelector("[data-failed]").textContent = "" }

  async save(event) {
    event.preventDefault()
    const form = event.target
    const failed = form.querySelector("[data-failed]")
    failed.textContent = ""
    const words = await this.ask(form.action, "POST", new FormData(form))
    if (words) {
      failed.textContent = words
      failed.scrollIntoView({ block: "nearest" })
    } else {
      document.getElementById("role-sheet").classList.add("hidden")
    }
  }

  // --- sending and drawing ---

  row(element) { return element.closest("[data-role-id]") }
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
      this.draw(await response.text())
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
    if (this.showRole) this.nameShowRole()
  }
}
