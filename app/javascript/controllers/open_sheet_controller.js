import { Controller } from "@hotwired/stimulus"

// Opens the window it wraps as soon as the page shows, for a page reached
// from a link that means "open this window".
export default class extends Controller {
  connect() {
    this.element.querySelector("[data-sheet]")?.classList.remove("hidden")
    this.element.querySelector("input[type='text']")?.focus()
  }
}
