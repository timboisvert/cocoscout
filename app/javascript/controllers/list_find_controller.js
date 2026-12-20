import { Controller } from "@hotwired/stimulus"

// "Find a person" above a list that is already on the page: rows whose
// data-name doesn't hold what is typed are hidden. Nothing is fetched.
export default class extends Controller {
  static targets = ["input", "row", "none"]

  filter() {
    const words = this.inputTarget.value.trim().toLowerCase()
    let shown = 0
    this.rowTargets.forEach(row => {
      const match = !words || (row.dataset.name || "").toLowerCase().includes(words)
      row.classList.toggle("hidden", !match)
      if (match) shown += 1
    })
    if (this.hasNoneTarget) this.noneTarget.classList.toggle("hidden", shown > 0)
  }
}
