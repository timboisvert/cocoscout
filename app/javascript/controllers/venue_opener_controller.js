import { Controller } from "@hotwired/stimulus"

// A button or link that opens a venue finder (shared/_venue_finder) by its
// id; change fills it in, to change something added before.
export default class extends Controller {
    static values = { window: String, change: Object }

    open(event) {
        event.preventDefault()
        document.getElementById(this.windowValue)?.dispatchEvent(new CustomEvent("venue-finder:open", { detail: this.hasChangeValue ? this.changeValue : null }))
    }
}
