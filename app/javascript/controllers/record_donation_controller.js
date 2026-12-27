import { Controller } from "@hotwired/stimulus"

// The Record a donation window: the pink button says what is being
// recorded ("Record $500.00"), and the window opens with the amount empty
// and today's date each time.
export default class extends Controller {
  static targets = ["amount", "submit"]

  connect() {
    this.update()
  }

  update() {
    if (!this.hasSubmitTarget) return
    const cents = Math.round(parseFloat(this.amountTarget.value.replace(/[$,\s]/g, "")) * 100)
    const words = cents > 0
      ? `Record ${(cents / 100).toLocaleString("en-US", { style: "currency", currency: "USD" })}`
      : "Record the donation"
    const label = this.submitTarget.querySelector("span") || this.submitTarget
    if (this.submitTarget.tagName === "INPUT") this.submitTarget.value = words
    else label.textContent = words
  }
}
