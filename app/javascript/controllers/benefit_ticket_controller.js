import { Controller } from "@hotwired/stimulus"

// A ticket type's window, where the box office allows benefit tickets
// (1.6): one very small link opens "Part of this price is a donation",
// which says how much of each ticket is one as the price and the value
// are typed. "Take this off" empties the value and puts the link back.
export default class extends Controller {
  static targets = ["link", "box", "value", "price", "words"]

  open() {
    this.boxTarget.classList.remove("hidden")
    this.linkTarget.classList.add("hidden")
    this.valueTarget.focus()
    this.show()
  }

  off() {
    this.valueTarget.value = ""
    this.boxTarget.classList.add("hidden")
    this.linkTarget.classList.remove("hidden")
    this.show()
  }

  show() {
    const price = this.amount(this.priceTarget.value)
    const value = this.amount(this.valueTarget.value)
    if (price === null || value === null) return this.wordsTarget.replaceChildren()

    if (value >= price) {
      this.wordsTarget.textContent = "The value has to be less than the price."
      return
    }
    const strong = document.createElement("strong")
    strong.textContent = (price - value).toLocaleString("en-US", { style: "currency", currency: "USD" })
    this.wordsTarget.replaceChildren("So ", strong, " of each ticket is a donation.")
  }

  amount(text) {
    const typed = text.replace(/[$,\s]/g, "")
    if (typed === "" || isNaN(Number(typed))) return null
    return Number(typed)
  }
}
