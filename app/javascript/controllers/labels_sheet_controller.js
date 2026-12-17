import { Controller } from "@hotwired/stimulus"

// The window for one person's "What they do" and "Good for", and for the
// lists themselves, each loaded when it's opened. Opened by a
// labels-sheet:open event on window: { url, title }.
export default class extends Controller {
  static targets = ["body"]
  static values = { listsUrl: String }

  open(event) { this.load(event.detail.url, event.detail.title) }
  lists() { this.load(this.listsUrlValue, "Change these lists") }

  // A button elsewhere on the page, with url and title params.
  ask(event) { window.dispatchEvent(new CustomEvent("labels-sheet:open", { detail: event.params })) }

  // The lists opened from a form that's still being filled in: they're saved
  // without leaving the page, the form is told, and it comes back.
  async save(event) {
    const sheet = document.getElementById("labels-sheet")
    if (!sheet.dataset.modalReturnTo) return
    event.preventDefault()
    const form = event.target
    const response = await fetch(form.action, { method: "POST", body: new FormData(form), headers: { Accept: "application/json" } }).catch(() => null)
    const data = await response?.json().catch(() => null)
    if (!response?.ok || !data) {
      form.querySelector("[data-failed]").textContent = data?.error || "The lists couldn’t be saved. Please try again."
      return
    }
    window.dispatchEvent(new CustomEvent("labels-sheet:changed", { detail: data }))
    sheet.querySelector("[aria-label='Close']").click()
  }

  async load(url, title) {
    const sheet = document.getElementById("labels-sheet")
    document.getElementById("labels-sheet-title").textContent = title
    this.bodyTarget.innerHTML = '<p class="py-10 text-center text-sm text-gray-500">Loading…</p>'
    sheet.classList.remove("hidden")
    try {
      const response = await fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } })
      if (!response.ok) throw new Error(response.status)
      this.bodyTarget.innerHTML = await response.text()
    } catch {
      this.bodyTarget.innerHTML = '<p class="py-10 text-center text-sm text-gray-700">This couldn’t be opened. Check your connection and try again.</p>'
    }
  }
}
