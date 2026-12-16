import { Controller } from "@hotwired/stimulus"

// A ticket page only its managers can see yet (tickets/_picker): everything
// on it works until the checkout, where it says why it stops.
export default class extends Controller {
    static targets = ["words"]

    stop(event) {
        event.preventDefault()
        this.wordsTarget.classList.remove("hidden")
    }
}
