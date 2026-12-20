import { Controller } from "@hotwired/stimulus"

// The People list (1.5.3): the person pressed is marked while their card
// loads beside it, and ticking several offers Decide for them together.
export default class extends Controller {
  static targets = ["tick", "several"]

  connect() {
    this.element.addEventListener("click", this.mark)
    this.tick()
  }

  disconnect() { this.element.removeEventListener("click", this.mark) }

  mark = (event) => {
    const link = event.target.closest("[data-person-row] a[data-turbo-frame]")
    if (!link) return
    this.element.querySelectorAll("[data-person-row]").forEach(row => {
      const here = row.contains(link)
      row.classList.toggle("bg-pink-50", here)
      row.classList.toggle("shadow-[inset_3px_0_0_#ec4899]", here)
    })
  }

  tick() {
    const any = this.tickTargets.some(box => box.checked)
    if (this.hasSeveralTarget) this.severalTarget.classList.toggle("hidden", !any)
  }
}
