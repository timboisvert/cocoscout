import { Controller } from "@hotwired/stimulus"

// A date priced Pay what you can (tickets/_pwyc_picker): how many tickets,
// and what the buyer would like to pay for each, one of the amounts offered
// or another amount typed in. The total is exact: count × amount. Nothing
// is chosen for the buyer, so Continue waits for a count and an amount.
// A buyer back from checkout still holds their tickets: the hold's token
// rides along so the old hold is swapped, not doubled (TicketCheckout).
export default class extends Controller {
    static targets = ["count", "minus", "plus", "quantity", "amount", "choice", "anotherButton", "anotherBox",
                      "other", "summary", "total", "submit", "error", "hold", "holdNote"]
    static values = { max: Number, listingId: Number, after: String, minimum: Number, another: Boolean, allIn: Boolean }

    connect() {
        this.count = 0
        this.cents = null
        try {
            const token = window.localStorage.getItem(`cocoscout:ticket-hold:${this.listingIdValue}`)
            if (token && this.hasHoldTarget) this.holdTarget.value = token
        } catch (_e) {
            // Private windows can refuse storage; the page works without it.
        }
        this.draw()
    }

    more() {
        if (this.count < this.maxValue) this.count += 1
        this.draw()
    }

    fewer() {
        if (this.count > 0) this.count -= 1
        this.draw()
    }

    choose(event) {
        this.cents = Number(event.currentTarget.dataset.cents)
        this.typing = false
        this.amountTarget.value = (this.cents / 100).toFixed(2)
        if (this.hasOtherTarget) {
            this.otherTarget.value = ""
            this.otherTarget.disabled = true
            this.anotherBoxTarget.hidden = true
        }
        this.draw()
    }

    another() {
        this.typing = true
        this.cents = null
        this.amountTarget.value = ""
        this.anotherBoxTarget.hidden = false
        this.otherTarget.disabled = false
        this.otherTarget.focus()
        this.typed()
    }

    // Dollars typed in ("15", "15.50"), checked as the server checks them.
    typed() {
        const text = this.otherTarget.value.replace(/[$,\s]/g, "")
        this.cents = /^\d+(\.\d{1,2})?$/.test(text) ? Math.round(parseFloat(text) * 100) : null
        this.draw()
    }

    problem() {
        if (this.cents === null) return null
        if (this.cents < this.minimumValue) return `Enter an amount of at least ${this.money(this.minimumValue)}.`
        if (this.cents > 0 && this.cents < 100) return "Enter $0.00 or an amount of at least $1.00."
        if (this.cents > 1000000) return "Enter an amount of $10,000.00 or less."
        return null
    }

    draw() {
        this.countTarget.textContent = this.count
        this.quantityTarget.value = this.count
        this.minusTarget.disabled = this.count === 0
        this.plusTarget.disabled = this.count >= this.maxValue
        this.choiceTargets.forEach((button) => {
            const on = !this.typing && this.cents !== null && Number(button.dataset.cents) === this.cents
            this.press(button, on)
        })
        if (this.hasAnotherButtonTarget) this.press(this.anotherButtonTarget, Boolean(this.typing))

        const problem = this.typing && this.otherTarget.value.trim() ? (this.cents === null ? "Enter an amount, like 15 or 15.50." : this.problem()) : null
        this.errorTarget.textContent = problem || ""
        this.errorTarget.classList.toggle("hidden", !problem)

        const ready = this.count > 0 && this.cents !== null && !problem
        this.submitTarget.disabled = !ready
        if (ready) {
            const each = this.count > 1 ? ` at ${this.money(this.cents)} each` : ` at ${this.money(this.cents)}`
            this.summaryTarget.textContent = `${this.count} ${this.count === 1 ? "ticket" : "tickets"}${each}${this.afterValue ? `, ${this.afterValue}` : ""}.`
            // With tax or fees on top, this is before them: the total comes at checkout.
            this.totalTarget.textContent = `${this.afterValue && !this.allInValue ? "Subtotal" : "Total"} ${this.money(this.count * this.cents)}`
        } else {
            this.summaryTarget.textContent = this.count === 0 ? "Choose how many tickets." : "Choose an amount."
            this.totalTarget.textContent = ""
        }
    }

    press(button, on) {
        button.setAttribute("aria-pressed", on ? "true" : "false")
        button.classList.toggle("!bg-pink-600", on)
        button.classList.toggle("!text-white", on)
        button.classList.toggle("!border-pink-600", on)
    }

    money(cents) {
        return `$${(cents / 100).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
    }
}
