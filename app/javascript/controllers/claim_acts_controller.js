import { Controller } from "@hotwired/stimulus"

// The claim page for several acts one person gave up, when different people
// may take different acts (Tim, 2026-12-12): every act starts ticked,
// unticking one leaves it for someone else, and the pink button counts what
// is left ticked. The button is in the claim form below the list, which the
// boxes join with form="claim-acts-form".
export default class extends Controller {
    static targets = ["row"]
    static values = { unit: { type: String, default: "act" }, units: { type: String, default: "acts" } }

    connect() {
        this.refresh()
    }

    refresh() {
        let ticked = 0
        this.rowTargets.forEach((row) => {
            const on = row.querySelector('input[type="checkbox"]').checked
            if (on) ticked += 1
            row.classList.toggle("bg-pink-50", on)
            row.querySelector("[data-left]")?.classList.toggle("hidden", on)
        })

        const button = document.querySelector("#claim-acts-form [data-claim-acts-button]")
        if (!button) return

        const words = ticked === 0 ? `Choose at least one ${this.unitValue}`
            : ticked === 1 ? `Claim this ${this.unitValue}`
                : `Claim these ${ticked} ${this.unitsValue}`
        button.disabled = ticked === 0
        const label = button.querySelector("span") || button
        label.textContent = words
    }
}
