import { Controller } from "@hotwired/stimulus"

// A row of radio pills (shared/radio_pills): the line under the row says
// what the chosen one is, from that radio's data-description.
export default class extends Controller {
    static targets = ["hint"]

    say(event) {
        if (!this.hasHintTarget) return

        this.hintTarget.textContent = event.target.dataset.description || ""
    }
}
