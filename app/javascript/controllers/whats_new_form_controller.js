import { Controller } from "@hotwired/stimulus"

// Superadmin's What's new form: shows only the fields the choices call for,
// and redraws what a reader sees as it is written.
export default class extends Controller {
  static targets = ["when", "buttonWords", "place", "address", "secondPlace", "secondAddress", "pagePicture", "icons",
    "onHome", "homeDays", "homeWords", "otherDays", "daysBox", "daysNumber", "notify", "preview", "readerWords", "words"]
  static values = { previewUrl: String }
  static token = "{{their address}}"

  connect() {
    this.arrange()
    this.paint()
  }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
    if (window.CSS?.highlights) CSS.highlights.delete("their-address")
  }

  changed() {
    this.arrange()
    this.paint()
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.redraw(), 350)
  }

  chosen(name) {
    return this.element.querySelector(`input[name="whats_new_item[${name}]"]:checked`)?.value
  }

  arrange() {
    const opens = this.chosen("opens")
    const page = this.chosen("launch_page")
    const show = (element, on) => { element.hidden = !on; element.classList.toggle("hidden", !on) }

    this.whenTargets.forEach(element => show(element, element.dataset.when === opens))
    show(this.buttonWordsTarget, opens !== "nothing")
    // The button's words belong to the choice they are for: one field, moved there.
    const home = this.element.querySelector(`[data-button-words][data-when="${opens}"]`)
    if (home && this.buttonWordsTarget.parentElement !== home) home.append(this.buttonWordsTarget)

    show(this.addressTarget, this.placeTarget.value === "")
    show(this.secondAddressTarget, this.secondPlaceTarget.value === "")
    const picture = opens === "launch_page" && page
    this.pagePictureTargets.forEach(element => show(element, picture && element.dataset.page === page))
    show(this.iconsTarget, !picture)

    show(this.homeDaysTarget, this.onHomeTarget.checked)
    show(this.daysBoxTarget, this.otherDaysTarget.checked)
    const days = this.otherDaysTarget.checked ? this.daysNumberTarget.value : this.chosen("home_days")
    this.homeWordsTarget.textContent = days
      ? `For ${days} ${days === "1" ? "day" : "days"}, or until they dismiss it. Only the newest card shows.`
      : "Until its days are up, or until they dismiss it. Only the newest card shows."
    this.readerWordsTarget.textContent = this.chosen("audience") === "production_teams" ? "As a production team sees it" : "As a performer sees it"
  }

  address() {
    this.wordsTarget.editor.insertString(this.constructor.token)
    this.wordsTarget.focus()
  }

  // Colors "their address" in the words, where the browser can.
  paint() {
    if (!window.CSS?.highlights || !window.Highlight) return

    const ranges = []
    const walker = document.createTreeWalker(this.wordsTarget, NodeFilter.SHOW_TEXT)
    while (walker.nextNode()) {
      let at = walker.currentNode.data.indexOf(this.constructor.token)
      while (at >= 0) {
        const range = new Range()
        range.setStart(walker.currentNode, at)
        range.setEnd(walker.currentNode, at + this.constructor.token.length)
        ranges.push(range)
        at = walker.currentNode.data.indexOf(this.constructor.token, at + 1)
      }
    }
    CSS.highlights.set("their-address", new Highlight(...ranges))
  }

  async redraw() {
    this.request?.abort()
    this.request = new AbortController()
    const form = new FormData(this.element)
    form.delete("_method")
    try {
      const answer = await fetch(this.previewUrlValue, {
        method: "POST", body: form, signal: this.request.signal,
        headers: { "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content }
      })
      if (answer.ok) this.previewTarget.innerHTML = await answer.text()
    } catch (error) {
      if (error.name !== "AbortError") throw error
    }
  }

  // Fills in the question with who it reaches.
  ask() {
    const people = Number(this.previewTarget.querySelector("[data-people]")?.dataset.people || 0).toLocaleString()
    const teams = this.chosen("audience") === "production_teams"
    const where = this.onHomeTarget.checked ? "What's new, with a card on Home," : "What's new"
    const told = this.notifyTarget.checked && !this.notifyTarget.disabled
      ? `Each of them is sent a notification, once.` : "No notification is sent."
    document.querySelectorAll("[data-whats-new-ask]").forEach(element => {
      element.textContent = `It appears in ${where} for ${people} ${teams ? "people on production teams" : "people with an account"}. ${told}`
    })
  }
}
