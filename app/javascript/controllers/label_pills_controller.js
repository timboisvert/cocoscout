import { Controller } from "@hotwired/stimulus"

// Pills in a form: the chosen ones show; Add brings out the rest to press,
// and Done puts away the ones that weren't. When the organization's lists are
// changed from that form the pills are redrawn, and what was chosen stays
// chosen, under its new name if it has one.
export default class extends Controller {
  static targets = ["pill", "add", "done", "blank"]
  static values = { kind: String, prefix: String }

  open() { this.show(true) }
  close() { this.show(false) }

  show(all) {
    this.all = all
    this.pillTargets.forEach(pill => { pill.style.display = all || pill.querySelector("input").checked ? "" : "none" })
    this.addTarget.classList.toggle("hidden", all)
    this.doneTarget.classList.toggle("hidden", !all)
  }

  changed(event) {
    const { names, renamed } = event.detail[this.kindValue]
    const chosen = new Set(this.pillTargets.map(pill => pill.querySelector("input")).filter(box => box.checked).map(box => renamed[box.value] || box.value))
    this.pillTargets.forEach(pill => pill.remove())
    this.addTarget.before(...names.map((name, i) => {
      const pill = this.blankTarget.content.firstElementChild.cloneNode(true)
      Object.assign(pill.querySelector("input"), { value: name, id: `${this.prefixValue}_${this.kindValue}_${i}`, checked: chosen.has(name) })
      pill.querySelector("span").textContent = name
      return pill
    }))
    this.show(!!this.all)
  }
}
