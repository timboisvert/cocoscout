import { Controller } from "@hotwired/stimulus"

// A rarely used field behind a small link: pressing the link shows the field.
export default class extends Controller {
    static targets = ["link", "field"]

    open() { this.show(true); this.input.focus() }
    close() { this.show(false) }
    openIfFilled() { if (this.input.value) this.show(true) }

    show(shown) {
        this.linkTarget.classList.toggle("hidden", shown)
        this.fieldTarget.classList.toggle("hidden", !shown)
    }

    get input() { return this.fieldTarget.querySelector("input, textarea") }
}
