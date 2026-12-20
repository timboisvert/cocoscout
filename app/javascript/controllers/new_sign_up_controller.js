import { Controller } from "@hotwired/stimulus"

// The New sign-up window (1.5.3). Choosing a production fills in its kinds
// of dates, its dates, and a name (unless one was typed). An open list gives
// the next place, so "They choose a spot" is only for a number of spots.
export default class extends Controller {
    static targets = ["production", "name", "kind", "date", "choose", "next", "chooseCard", "hold"]
    static values = { choices: Object }

    connect() { this.named = this.nameTarget.value !== this.defaultName(); this.spots() }

    typed() { this.named = this.nameTarget.value.trim() !== "" }

    production() {
        const choice = this.choicesValue[this.productionTarget.value]
        if (!choice) return
        this.fill(this.kindTarget, [["Every kind", "all"], ...choice.kinds])
        this.fill(this.dateTarget, choice.dates, "No dates coming up")
        if (!this.named) this.nameTarget.value = choice.name
    }

    spots(event) {
        const open = this.element.querySelector("input[name='sign_up[spots]']:checked")?.value === "open"
        this.chooseTarget.disabled = open
        this.chooseCardTarget.classList.toggle("opacity-60", open)
        // An open list gives the next place; back on a number of spots, the
        // choice returns to what it was before the list took it.
        if (open) {
            if (!this.wasOpen) this.choseBefore = this.chooseTarget.checked
            this.nextTarget.checked = true
        } else if (this.wasOpen && this.choseBefore) {
            this.chooseTarget.checked = true
        }
        this.wasOpen = open
        // Holding spots back is for numbered spots only.
        if (this.hasHoldTarget) this.holdTarget.classList.toggle("hidden", open)
    }

    defaultName() { return this.choicesValue[this.productionTarget.value]?.name || "" }

    fill(select, options, empty) {
        select.replaceChildren(...(options.length ? options : [[empty, ""]]).map(([label, value]) => new Option(label, value)))
    }
}
