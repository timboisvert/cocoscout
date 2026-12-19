import { Controller } from "@hotwired/stimulus"

// Cast in a show, in an audition's Decide (1.5.3): a window to choose a
// production's dates and a part. Each date chosen becomes a box in the form
// (casts[], "show:role"); the part is matched by name on each date, since a
// date can have parts of its own. Unticking a chosen line takes it off.
export default class extends Controller {
  static targets = ["sheet", "production", "dates", "part", "note", "failed", "boxes", "shown", "empty"]
  static values = { productions: Array }

  connect() { this.render() }

  open() {
    this.sheetTarget.classList.remove("hidden")
    this.failedTarget.classList.add("hidden")
    this.production()
  }

  close() { this.sheetTarget.classList.add("hidden") }

  backdrop(event) { if (event.target === this.sheetTarget) this.close() }

  current() {
    const id = this.hasProductionTarget ? Number(this.productionTarget.value) : this.productionsValue[0]?.id
    return this.productionsValue.find(p => p.id === id)
  }

  production() {
    const production = this.current()
    this.datesTarget.replaceChildren(...(production?.shows || []).map(show => {
      const label = document.createElement("label")
      label.className = "flex cursor-pointer items-center gap-3 px-3 py-2.5"
      const box = document.createElement("input")
      Object.assign(box, { type: "checkbox", value: show.id })
      box.className = "h-4.5 w-4.5 rounded border-gray-300 text-pink-600 focus:ring-pink-500 accent-pink-500"
      box.addEventListener("change", () => this.parts())
      const words = document.createElement("span")
      words.className = "text-[15px] text-gray-900"
      words.textContent = show.words
      label.append(box, words)
      return label
    }))
    this.parts()
  }

  ticked() {
    const production = this.current()
    const ids = [...this.datesTarget.querySelectorAll("input:checked")].map(box => Number(box.value))
    return (production?.shows || []).filter(show => ids.includes(show.id))
  }

  // The parts on any ticked date (or on the first date, before any is ticked).
  parts() {
    const shows = this.ticked()
    const from = shows.length ? shows : (this.current()?.shows || []).slice(0, 1)
    const names = [...new Set(from.flatMap(show => show.roles.map(role => role.name)))]
    const was = this.partTarget.value
    this.partTarget.replaceChildren(...names.map(name => new Option(name, name, false, name === was)))
    const missing = shows.filter(show => !show.roles.some(role => role.name === this.partTarget.value))
    this.noteTarget.textContent = missing.length ? `${missing.map(s => s.words).join(", ")} ${missing.length === 1 ? "has" : "have"} no such part.` : ""
  }

  add() {
    const shows = this.ticked()
    const part = this.partTarget.value
    if (!shows.length || !part) {
      this.failedTarget.textContent = "Tick at least one date, and choose a part."
      this.failedTarget.classList.remove("hidden")
      return
    }
    const production = this.current()
    shows.forEach(show => {
      const role = show.roles.find(r => r.name === part)
      if (!role) return
      const value = `${show.id}:${role.id}`
      if (this.boxesTarget.querySelector(`input[value="${value}"]`)) return
      const box = document.createElement("input")
      Object.assign(box, { type: "checkbox", name: "casts[]", value, checked: true })
      box.dataset.words = show.words
      box.dataset.role = part
      box.dataset.production = production.name
      this.boxesTarget.append(box)
    })
    this.close()
    this.render()
  }

  // One line per part and production: its dates, with a box to untick.
  render() {
    const boxes = [...this.boxesTarget.querySelectorAll("input")]
    this.shownTarget.replaceChildren(...boxes.map(box => {
      const label = document.createElement("label")
      label.className = "flex cursor-pointer items-start gap-3 rounded-lg border border-gray-200 px-3 py-2"
      const tick = document.createElement("input")
      Object.assign(tick, { type: "checkbox", checked: box.checked })
      tick.className = "mt-0.5 h-4.5 w-4.5 rounded border-gray-300 text-pink-600 focus:ring-pink-500 accent-pink-500"
      tick.setAttribute("aria-label", `Cast on ${box.dataset.words} as ${box.dataset.role}`)
      tick.addEventListener("change", () => { box.checked = tick.checked; this.render() })
      const words = document.createElement("span")
      words.className = `text-[15px] ${box.checked ? "text-gray-900" : "text-gray-500 line-through"}`
      words.textContent = `${box.dataset.production}: ${box.dataset.words} · ${box.dataset.role}`
      label.append(tick, words)
      return label
    }))
    this.emptyTarget.classList.toggle("hidden", boxes.length > 0)
  }
}
