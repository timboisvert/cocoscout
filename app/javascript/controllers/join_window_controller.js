import { Controller } from "@hotwired/stimulus"

// Joining two venues: what moves depends on which one is kept.
export default class extends Controller {
    static targets = ["choice", "moving"]

    show() {
        const keep = this.choiceTargets.find((one) => one.checked)?.value
        this.movingTargets.forEach((one) => one.classList.toggle("hidden", one.dataset.keep !== keep))
    }
}
