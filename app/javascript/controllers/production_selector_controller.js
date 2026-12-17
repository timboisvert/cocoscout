import { Controller } from "@hotwired/stimulus"

// Drives the production selector (shared/production_selector). Long lists open
// with the search box and the recently used ones; the full list sits behind
// "Show all". Typing shows the full list, filtered on every keystroke;
// clearing the search goes back to how it was. On a page a row submits the
// form or is a link, so choosing needs no script; in a window that adds
// productions, a row is handed back with a production-selector:pick event.
export default class extends Controller {
  static targets = ["search", "row", "recents", "allList", "box", "showAll", "empty"]

  connect() {
    this.markAdded = this.markAdded.bind(this)
    window.addEventListener("production-selector:added", this.markAdded)
  }

  disconnect() {
    window.removeEventListener("production-selector:added", this.markAdded)
  }

  showAll() {
    this.expanded = true
    if (this.hasRecentsTarget) this.recentsTarget.style.display = "none"
    this.allListTarget.style.display = ""
    if (this.hasShowAllTarget) this.showAllTarget.style.display = "none"
  }

  filter() {
    const query = this.searchTarget.value.trim().toLowerCase()

    // A list with a "Show all" button starts folded.
    if (this.hasShowAllTarget && !this.expanded) {
      if (this.hasRecentsTarget) this.recentsTarget.style.display = query ? "none" : ""
      this.allListTarget.style.display = query ? "" : "none"
      this.showAllTarget.style.display = query ? "none" : ""
    }

    let visible = 0
    this.rowTargets.forEach(row => {
      const match = !query || row.dataset.name.includes(query)
      row.style.display = match ? "" : "none"
      if (match) visible++
    })
    if (this.hasBoxTarget) this.boxTarget.style.display = visible ? "" : "none"
    if (this.hasEmptyTarget) this.emptyTarget.style.display = visible ? "none" : ""
  }

  // Return in the search box isn't a choice.
  stop(event) { event.preventDefault() }

  pick(event) {
    const { productionId, productionName } = event.currentTarget.dataset
    window.dispatchEvent(new CustomEvent("production-selector:pick", { detail: { id: productionId, name: productionName } }))
  }

  // The window underneath says which ones it has: { ids: ["12"] }
  markAdded(event) {
    const ids = event.detail.ids
    this.element.querySelectorAll("[data-production-id]").forEach(row => {
      const added = ids.includes(row.dataset.productionId)
      row.disabled = added
      row.querySelector("[data-added]")?.classList.toggle("hidden", !added)
      row.querySelector("[data-add]")?.classList.toggle("hidden", added)
    })
  }
}
