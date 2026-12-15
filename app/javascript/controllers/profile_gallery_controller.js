import { Controller } from "@hotwired/stimulus"

// A performer's photos open large over the page. At the top of their profile,
// a small photo under the headshot trades places with the one in the frame.
export default class extends Controller {
  static targets = ["dialog", "image", "main"]

  swap(event) {
    const small = event.currentTarget, main = this.mainTarget
    const keys = ["shown", "small", "large", "alt"]
    keys.forEach(key => { [small.dataset[key], main.dataset[key]] = [main.dataset[key], small.dataset[key]] })
    this.draw(main, "shown")
    this.draw(small, "small")
  }

  draw(button, size) {
    const picture = button.querySelector("img")
    picture.src = button.dataset[size]
    picture.alt = button.dataset.alt
  }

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
