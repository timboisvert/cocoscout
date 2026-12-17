import { Controller } from "@hotwired/stimulus"

// Pills in a form: the chosen ones show; Add brings out the rest to press,
// and Done puts away the ones that weren't.
export default class extends Controller {
  static targets = ["pill", "add", "done"]

  open() { this.show(true) }
  close() { this.show(false) }

  show(all) {
    this.pillTargets.forEach(pill => { pill.style.display = all || pill.querySelector("input").checked ? "" : "none" })
    this.addTarget.classList.toggle("hidden", all)
    this.doneTarget.classList.toggle("hidden", !all)
  }
}
