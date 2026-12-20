import { Controller } from "@hotwired/stimulus"

// Choosing people from a list in a window (Request availability): a pool's
// button ticks everyone in it, or unticks them when all already are; a
// search keeps to the names that match; the count follows the ticks.
export default class extends Controller {
  static targets = ["box", "row", "count"]

  pool({ params: { pool } }) {
    const boxes = this.boxTargets.filter((box) => box.dataset.pools.split(" ").includes(String(pool)))
    const tick = !boxes.every((box) => box.checked)
    boxes.forEach((box) => { box.checked = tick })
    this.count()
  }

  search(event) {
    const words = event.target.value.toLowerCase().split(/\s+/).filter(Boolean)
    this.rowTargets.forEach((row) => { row.hidden = !words.every((word) => row.dataset.name.includes(word)) })
  }

  count() {
    if (this.hasCountTarget) this.countTarget.textContent = this.boxTargets.filter((box) => box.checked).length
  }
}
