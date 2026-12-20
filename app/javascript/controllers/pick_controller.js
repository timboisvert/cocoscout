import { Controller } from "@hotwired/stimulus"

// One list in an audition's Decide (1.5.3): only what is chosen shows, and
// a window searches and ticks the rest. The window's boxes are the form's own
// fields, so what shows is read from them. Cancel puts the ticks back as they
// were when the window opened.
export default class extends Controller {
  static targets = ["sheet", "search", "list", "none", "add", "shown", "empty"]
  static values = { rows: Boolean, field: String }

  connect() { this.render() }

  open() {
    this.before = this.boxes().map(box => box.checked)
    this.sheetTarget.classList.remove("hidden")
    this.searchTarget.value = ""
    this.search()
    this.searchTarget.focus()
  }

  done() { this.sheetTarget.classList.add("hidden"); this.render() }

  cancel() {
    if (this.before) this.boxes().forEach((box, i) => { if (i < this.before.length) box.checked = this.before[i] })
    this.boxes().slice(this.before?.length || 0).forEach(box => box.closest("[data-pick-option]").remove())
    this.done()
  }

  backdrop(event) { if (event.target === this.sheetTarget) this.cancel() }

  changed() { this.render() }

  search() {
    const words = this.searchTarget.value.trim().toLowerCase()
    let shown = 0
    this.element.querySelectorAll("[data-pick-option]").forEach(option => {
      const match = !words || option.dataset.name.includes(words)
      option.classList.toggle("hidden", !match)
      if (match) shown++
    })
    const exact = this.boxes().some(box => box.dataset.words.toLowerCase() === words)
    if (this.hasAddTarget) {
      this.addTarget.classList.toggle("hidden", !words || exact)
      this.addTarget.textContent = `Add “${this.searchTarget.value.trim()}” to the organization’s list`
    }
    this.noneTarget.classList.toggle("hidden", shown > 0 || (this.hasAddTarget && words && !exact))
  }

  // Enter ticks the one match, or adds what was typed.
  enter(event) {
    event.preventDefault()
    const visible = [...this.element.querySelectorAll("[data-pick-option]:not(.hidden) input")]
    if (visible.length === 1) { visible[0].checked = true; this.render() }
    else if (this.hasAddTarget && !this.addTarget.classList.contains("hidden")) this.add()
  }

  add() {
    const name = this.searchTarget.value.trim()
    if (!name) return
    const label = document.createElement("label")
    label.className = "flex cursor-pointer items-center gap-3 rounded-lg px-2 py-2.5 hover:bg-gray-50"
    label.dataset.pickOption = ""
    label.dataset.name = name.toLowerCase()
    const box = document.createElement("input")
    Object.assign(box, { type: "checkbox", name: this.fieldValue, value: name, checked: true })
    box.dataset.words = name
    box.dataset.action = "change->pick#changed"
    box.className = "h-4.5 w-4.5 flex-none rounded border-gray-300 text-pink-600 focus:ring-pink-500 accent-pink-500"
    const words = document.createElement("span")
    words.className = "text-[15px] text-gray-900"
    words.textContent = name
    label.append(box, words)
    this.listTarget.insertBefore(label, this.noneTarget)
    this.searchTarget.value = ""
    this.search()
    this.render()
  }

  boxes() { return [...this.listTarget.querySelectorAll("input[type=checkbox]")] }

  render() {
    const chosen = this.boxes().filter(box => box.checked)
    this.shownTarget.replaceChildren(...chosen.map(box => this.rowsValue ? this.row(box) : this.chip(box)))
    this.shownTarget.className = this.rowsValue ? "mt-2 divide-y divide-gray-100 rounded-lg border border-gray-200" : "mt-2 flex flex-wrap gap-2"
    this.shownTarget.classList.toggle("hidden", chosen.length === 0)
    this.emptyTarget.classList.toggle("hidden", chosen.length > 0)
  }

  chip(box) {
    const chip = document.createElement("span")
    chip.className = "rounded-full border border-gray-300 px-3 py-1 text-sm text-gray-900"
    chip.textContent = box.dataset.words
    return chip
  }

  row(box) {
    const row = document.createElement("div")
    row.className = "px-3 py-2"
    const name = document.createElement("div")
    name.className = "text-[15px] font-medium text-gray-900"
    name.textContent = box.dataset.words
    row.append(name)
    if (box.dataset.more) {
      const more = document.createElement("div")
      more.className = "text-sm text-gray-600"
      more.textContent = box.dataset.more
      row.append(more)
    }
    return row
  }
}
