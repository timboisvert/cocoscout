import { Controller } from "@hotwired/stimulus"

// The profile card: a person at a glance, wherever they appear. A press on a
// plain link to a person's page (their name or headshot on casting, sign-ups,
// Contacts, and so on) opens their card in a sheet instead of leaving the
// page; the card's "Full profile" button goes on to the page itself.
//
// Left alone: a press with a modifier key or another mouse button (so a new
// tab still opens the page), a link that opens elsewhere, a link marked
// data-profile-card="false", a link to the page you are already on, a press
// another script already handled, and anything inside the card.
const PERSON_PAGE = /^\/manage\/(?:contacts\/)?people\/(\d+)\/?$/

export default class extends Controller {
  static targets = ["body"]
  static values = { url: String, sheetId: String }

  get sheet() { return document.getElementById(this.sheetIdValue) }

  async open(event) {
    if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    const link = event.target.closest?.("a[href]")
    if (!link || link.target === "_blank" || link.dataset.profileCard === "false" || this.element.contains(link)) return
    if (link.dataset.turboMethod || link.hasAttribute("download")) return

    const address = new URL(link.href, window.location.href)
    const person = address.origin === window.location.origin && address.pathname.match(PERSON_PAGE)
    if (!person || address.pathname === window.location.pathname) return

    event.preventDefault()
    const asked = this.asked = person[1]
    this.bodyTarget.innerHTML = '<p class="py-10 text-center text-gray-600">Loading…</p>'
    this.sheet.classList.remove("hidden")
    this.returnTo = link

    let card = null
    try {
      const response = await fetch(this.urlValue.replace(":id", asked), { headers: { "Accept": "text/html", "X-Requested-With": "XMLHttpRequest" } })
      if (response.ok) card = await response.text()
    } catch { card = null }
    if (this.asked !== asked) return

    // No card to show (the person left, or the connection dropped): the link
    // does what it always did.
    if (card === null) return window.location.assign(link.href)
    this.bodyTarget.innerHTML = card
    this.sheet.querySelector("[aria-label='Close']")?.focus({ preventScroll: true })
  }

  // The sheet closes by its own X, Escape, or a press outside it (the modal
  // controller). Whatever was playing stops, and the keyboard goes back to
  // the name that was pressed.
  closed() {
    this.asked = null
    this.bodyTarget.innerHTML = ""
    this.returnTo?.focus?.({ preventScroll: true })
    this.returnTo = null
  }

  connect() {
    this.watcher = new MutationObserver(() => { if (this.sheet.classList.contains("hidden") && this.bodyTarget.innerHTML) this.closed() })
    this.watcher.observe(this.sheet, { attributes: true, attributeFilter: ["class"] })
    this.escape = (event) => { if (event.key === "Escape" && !this.sheet.classList.contains("hidden")) this.sheet.classList.add("hidden") }
    document.addEventListener("keydown", this.escape)
  }

  disconnect() {
    this.watcher?.disconnect()
    document.removeEventListener("keydown", this.escape)
  }
}
