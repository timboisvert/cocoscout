import { Controller } from "@hotwired/stimulus"

// Not this time, in an audition's Decide: the pools and dates are set aside
// while it is ticked (the server leaves them out too).
export default class extends Controller {
  static targets = ["choosing", "no"]

  connect() { this.notThisTime() }

  notThisTime() {
    const no = this.hasNoTarget && this.noTarget.checked
    this.choosingTarget.querySelectorAll("[data-pick='pools'], [data-pick='cast']").forEach(part => {
      part.classList.toggle("opacity-50", no)
      part.querySelectorAll("button").forEach(button => { button.disabled = no })
    })
  }
}
