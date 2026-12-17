import { Controller } from "@hotwired/stimulus"

// Set up casting: a saved lineup is offered only for a new lineup each
// date, and the button says what comes next.
export default class extends Controller {
  static targets = ["way", "lineup", "go"]

  connect() { this.draw() }

  draw() {
    const way = this.wayTargets.find((one) => one.checked)?.value
    if (this.hasLineupTarget) this.lineupTarget.hidden = way !== "lineup"
    const button = this.goTarget.querySelector("button")
    const label = button.querySelector("span") || button
    label.textContent = way === "none" ? "Save" : "Continue to who you cast from"
  }
}
