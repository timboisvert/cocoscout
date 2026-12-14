import { Controller } from "@hotwired/stimulus"

// A performer's photos open large over the page.
export default class extends Controller {
  static targets = ["dialog", "image"]

  open(event) {
    const photo = event.currentTarget
    this.imageTarget.src = photo.dataset.large
    this.imageTarget.alt = photo.dataset.alt || ""
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  // A click on the dark area around the photo closes it.
  outside(event) {
    if (event.target === this.dialogTarget) this.close()
  }
}
