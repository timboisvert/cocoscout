import { Controller } from "@hotwired/stimulus"

// "How would you like to audition?" (Tim's drawing P-audition-choice): in
// person shows the sessions to tick, by video shows the video link. The
// other way's part is hidden, and its inputs go quiet so they don't block
// the form.
export default class extends Controller {
  static targets = ["way", "part"]

  connect() {
    this.pick()
  }

  pick() {
    const chosen = this.wayTargets.find((input) => input.checked)?.value
    this.partTargets.forEach((part) => {
      const shown = part.dataset.way === chosen
      part.hidden = !shown
      part.querySelectorAll("input, textarea").forEach((input) => {
        if (input.dataset.wasRequired === undefined) input.dataset.wasRequired = input.required ? "1" : "0"
        input.required = shown && input.dataset.wasRequired === "1"
      })
    })
  }
}
