import { Controller } from "@hotwired/stimulus"

// A button or link that opens a venue finder (shared/_venue_finder) by its id.
export default class extends Controller {
    static values = { window: String }

    open(event) {
        event.preventDefault()
        document.getElementById(this.windowValue)?.dispatchEvent(new CustomEvent("venue-finder:open"))
    }
}
