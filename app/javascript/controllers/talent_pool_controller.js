import { Controller } from "@hotwired/stimulus"

// A talent pool's page: search and the three filters, choosing people, and
// opening the windows that act on them (a row's own dot menu acts on that one
// person). Adding people goes through the shared People Picker; the page
// reloads when the picker closes, so several can be added in one go.
export default class extends Controller {
  static targets = ["row", "box", "all", "bar", "count", "phoneBar", "phoneCount", "search", "chip", "nobody", "ids", "names"]
  static values = { addUrl: String, labelsUrl: String, listsUrl: String }

  connect() {
    this.show = "all"
    this.refresh()
  }

  disconnect() { this.watcher?.disconnect() }

  // --- finding people
  choose(event) {
    this.show = event.currentTarget.dataset.filter
    this.chipTargets.forEach(chip => chip.setAttribute("aria-pressed", chip.dataset.filter === this.show))
    this.filter()
  }

  filter() {
    const query = this.hasSearchTarget ? this.searchTarget.value.trim().toLowerCase() : ""
    let shown = 0
    this.rowTargets.forEach(row => {
      const { name, lately, never } = row.dataset
      const fits = this.show === "all" || (this.show === "never" ? never === "true" : lately !== "true")
      const match = fits && name.toLowerCase().includes(query)
      row.classList.toggle("hidden", !match)
      row.classList.toggle("sm:!hidden", !match)
      // Nobody stays chosen out of sight.
      const box = row.querySelector("[data-talent-pool-target='box']")
      if (!match && box) box.checked = false
      if (match) shown++
    })
    if (this.hasNobodyTarget) this.nobodyTarget.classList.toggle("hidden", shown > 0)
    this.refresh()
  }

  // --- choosing
  toggleAll() {
    this.visibleBoxes().forEach(box => { box.checked = this.allTarget.checked })
    this.refresh()
  }

  selected() { this.refresh() }

  visibleBoxes() { return this.boxTargets.filter(box => !box.closest("[data-talent-pool-target='row']").classList.contains("hidden")) }

  refresh() {
    const count = this.boxTargets.filter(box => box.checked).length
    if (this.hasBarTarget) {
      this.barTarget.classList.toggle("hidden", !count)
      this.barTarget.classList.toggle("flex", !!count)
      this.countTarget.textContent = `${count} ${count === 1 ? "person" : "people"} selected`
    }
    if (this.hasPhoneBarTarget) {
      this.phoneBarTarget.classList.toggle("hidden", !count)
      this.phoneBarTarget.classList.toggle("flex", !!count)
      this.phoneCountTarget.textContent = `${count} selected`
    }
    if (this.hasAllTarget) {
      const boxes = this.visibleBoxes()
      this.allTarget.checked = count > 0 && count === boxes.length
      this.allTarget.indeterminate = count > 0 && count < boxes.length
    }
  }

  // Who a button is about: the person whose menu it's in, or everyone chosen.
  people(event) {
    const id = event.currentTarget.dataset.personId
    const rows = id ? this.rowTargets.filter(row => row.dataset.personId === id)
      : this.rowTargets.filter(row => row.querySelector("[data-talent-pool-target='box']")?.checked)
    return rows.map(row => ({ id: row.dataset.personId, name: row.dataset.name }))
  }

  // --- the windows
  remove(event) {
    const people = this.people(event)
    const words = people.length === 1 ? `Remove ${people[0].name}` : `Remove ${people.length} people`
    this.openFor("remove-people", people, words)
    this.removeWords = people.length === 1 ? "Remove" : words
    this.nameRemove()
  }

  // The button says which of the two it does.
  nameRemove() {
    const button = document.querySelector("button[form='remove-people-form'] span")
    const leaving = document.querySelector("#remove-people-form [name='how'][value='production']")?.checked
    if (button) button.textContent = leaving ? "Leave out" : this.removeWords
  }

  copy(event) { this.openFor("copy-people", this.people(event), "Add to another pool") }

  labels(event) {
    const people = this.people(event)
    if (people.length === 1) {
      this.closeSheets()
      window.dispatchEvent(new CustomEvent("labels-sheet:open", { detail: { url: this.labelsUrlValue.replace("PERSON", people[0].id), title: people[0].name } }))
    } else {
      this.openFor("labels-for-several", people, "Set what they do")
    }
  }

  openLists() {
    window.dispatchEvent(new CustomEvent("labels-sheet:open", { detail: { url: this.listsUrlValue, title: "The lists of what people do" } }))
  }

  openFor(id, people, title) {
    const sheet = document.getElementById(id)
    if (!sheet || !people.length) return
    this.closeSheets()
    document.getElementById(`${id}-title`).textContent = title
    sheet.querySelectorAll("[data-talent-pool-target='ids']").forEach(holder => {
      holder.replaceChildren(...people.map(person => Object.assign(document.createElement("input"), { type: "hidden", name: "person_ids[]", value: person.id })))
    })
    sheet.querySelectorAll("[data-talent-pool-target='names']").forEach(holder => { holder.textContent = people.length > 1 ? `${this.sentence(people.map(person => person.name))}. ` : "" })
    sheet.classList.remove("hidden")
  }

  closeSheets() { this.element.querySelectorAll("[data-sheet]").forEach(sheet => sheet.classList.add("hidden")) }

  sentence(names) {
    if (names.length > 6) names = [...names.slice(0, 5), `${names.length - 5} more people`]
    return names.length < 3 ? names.join(" and ") : `${names.slice(0, -1).join(", ")}, and ${names.at(-1)}`
  }

  // --- adding
  openPicker(event) {
    event.preventDefault()
    window.dispatchEvent(new CustomEvent("people-picker:open", { detail: { id: "pool-picker" } }))
    const sheet = document.getElementById("pool-picker")
    this.watcher ||= new MutationObserver(() => {
      if (sheet.classList.contains("hidden")) this.finished()
    })
    this.watcher.observe(sheet, { attributes: true, attributeFilter: ["class"] })
  }

  async picked(event) {
    const pick = event.detail
    if (pick.picker !== "pool-picker") return
    this.adding = (this.adding || Promise.resolve()).then(() => this.add(pick))
  }

  async add(pick) {
    const body = pick.invite ? { invite: true, name: pick.name, email: pick.email } : { person_id: pick.id }
    try {
      const response = await fetch(this.addUrlValue, {
        method: "POST",
        headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content },
        body: JSON.stringify(body)
      })
      const data = await response.json().catch(() => ({}))
      if (!response.ok) throw new Error(data.error || `${pick.name || pick.email} couldn't be added. Please try again.`)
      this.added = [...(this.added || []), data.message]
    } catch (error) {
      this.failed = error.message
    }
  }

  say(words) {
    const bar = document.createElement("div")
    bar.dataset.controller = "notice"
    bar.dataset.noticeTimeoutValue = "5000"
    bar.dataset.noticeTarget = "container"
    bar.className = "fixed top-0 left-1/2 -translate-x-1/2 z-50 max-w-lg px-6 py-3 bg-red-600 text-white font-medium shadow-lg rounded-b-lg"
    bar.textContent = words
    document.body.appendChild(bar)
  }

  async finished() {
    await this.adding
    if (this.failed) {
      this.say(this.failed)
      this.failed = null
    } else if (this.added?.length) {
      window.Turbo ? window.Turbo.visit(window.location.href, { action: "replace" }) : window.location.reload()
    }
  }
}
