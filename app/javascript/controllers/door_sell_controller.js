import { Controller } from "@hotwired/stimulus"
import { orderTotalCents, money } from "controllers/lib/ticket_pricing"

// Selling at the door (door/show): − / + per ticket type, and what each way
// of paying comes to. Cash is the tickets and their tax (no tax on top when
// the box office holds cash's tax included in the price: each row's cash-tax says);
// card or phone pay is the online price, fees and all (the buyer pays on
// their own phone).
export default class extends Controller {
    static targets = ["row", "input", "count", "minus", "plus", "cardButton", "cashButton", "compButton", "tapButton", "buyerName", "buyerEmail", "buyerError",
                      "donation", "donationWords", "donationButton", "donationOtherButton", "donationOther", "donationAmount"]
    static values = { feeMode: String, platformFee: Number, perMille: Number, fixed: Number, tapPerMille: Number, tapFixed: Number,
                      cardLabel: { type: String, default: "Card or phone pay" }, tapLabel: { type: String, default: "Tap to Pay on iPhone" },
                      buyerRequired: Boolean }

    connect() {
        this.render()
        this.checkBuyer = this.checkBuyer.bind(this)
        this.element.addEventListener("submit", this.checkBuyer)
    }

    disconnect() {
        this.element.removeEventListener("submit", this.checkBuyer)
    }

    // Selling ahead of the door opening is presale: cash, tap and comp need
    // their name and email here. Card asks on the buyer's own phone.
    checkBuyer(event) {
        if (!this.buyerRequiredValue || !this.hasBuyerNameTarget) return
        if (event.submitter?.value === "card") return
        // A donation by itself sends no tickets, so it needs no name or email.
        if (this.ticketCount() === 0 && this.donationCents() > 0) return

        const email = this.buyerEmailTarget
        const missing = !this.buyerNameTarget.value.trim() ? this.buyerNameTarget
            : (!email.value.trim() || !email.checkValidity()) ? email : null
        this.buyerErrorTarget.classList.toggle("hidden", !missing)
        if (missing) {
            event.preventDefault()
            event.stopImmediatePropagation()
            missing.focus()
        }
    }

    increment(event) {
        this.step(event, 1)
    }

    decrement(event) {
        this.step(event, -1)
    }

    step(event, by) {
        const row = event.currentTarget.closest("[data-door-sell-target='row']")
        const input = row.querySelector("[data-door-sell-target='input']")
        const max = Number(row.dataset.max)
        input.value = Math.min(max, Math.max(0, Number(input.value) + by))
        this.render()
    }

    // The Donation line: one of the organization's amounts (tapped again, it
    // comes off), or another amount typed in whole dollars.
    donate(event) {
        const amount = Number(event.currentTarget.dataset.amount)
        this.setDonation(this.donationDollars() === amount && !this.typingDonation ? 0 : amount, false)
    }

    otherDonation() {
        if (this.typingDonation) return this.setDonation(0, false)
        this.setDonation(0, true)
        this.donationAmountTarget.value = ""
        this.donationAmountTarget.focus()
    }

    typedDonation() {
        const dollars = Math.floor(Number(this.donationAmountTarget.value))
        const max = Number(this.donationAmountTarget.max)
        this.donationTarget.value = dollars >= 1 && dollars <= max ? dollars : 0
        this.render()
    }

    setDonation(dollars, typing) {
        this.typingDonation = typing
        this.donationTarget.value = dollars
        this.donationOtherTarget.classList.toggle("hidden", !typing)
        this.render()
    }

    donationDollars() {
        return this.hasDonationTarget ? Number(this.donationTarget.value) || 0 : 0
    }

    donationCents() {
        return this.donationDollars() * 100
    }

    ticketCount() {
        return this.rowTargets.reduce((sum, row) => {
            if (row.dataset.product === "1") return sum
            return sum + Number(row.querySelector("[data-door-sell-target='input']").value) * Number(row.dataset.admits || 1)
        }, 0)
    }

    render() {
        let count = 0
        let base = 0
        let cash = 0
        let paid = 0
        let products = 0
        this.rowTargets.forEach((row) => {
            const n = Number(row.querySelector("[data-door-sell-target='input']").value)
            const price = Number(row.dataset.price)
            const product = row.dataset.product === "1"
            // A 4-pack admits four: four tickets, four 50¢ fees.
            const admits = Number(row.dataset.admits || 1)
            // A product (a bottle) adds its price and tax, never our 50¢, and
            // only goes with a ticket.
            if (product) products += n
            else count += n * admits
            base += n * (price + Number(row.dataset.tax))
            cash += n * (price + Number(row.dataset.cashTax ?? row.dataset.tax))
            if (price > 0 && !product) paid += n * admits
            row.querySelector("[data-door-sell-target='count']").textContent = n
            row.querySelector("[data-door-sell-target='minus']").disabled = n === 0
            row.querySelector("[data-door-sell-target='plus']").disabled = n >= Number(row.dataset.max)
        })

        // The donation goes on top of each way of paying. A card's fee
        // choice comes next, so its button shows the amount before it.
        const gift = this.donationCents()
        const nothing = count === 0 && gift === 0
        this.renderDonation(gift)

        const card = orderTotalCents({ base, paid, feeMode: this.feeModeValue, platformFee: this.platformFeeValue,
            perMille: this.perMilleValue, fixed: this.fixedValue })
        this.label(this.cardButtonTarget, nothing ? this.cardLabelValue : `${this.cardLabelValue} · ${money(card + gift)}`)
        this.label(this.cashButtonTarget, nothing ? "Cash" : `Cash · ${money(cash + gift)}`)
        ;[this.cardButtonTarget, this.cashButtonTarget].forEach((button) => { button.disabled = nothing })
        // Tap to Pay (the app): the same sale at Stripe's in-person rate.
        if (this.hasTapButtonTarget) {
            const tap = orderTotalCents({ base, paid, feeMode: this.feeModeValue, platformFee: this.platformFeeValue,
                perMille: this.tapPerMilleValue, fixed: this.tapFixedValue })
            // Never greyed out (Apple's Tap to Pay 5.3): with nothing picked it says so instead.
            this.label(this.tapButtonTarget, nothing ? this.tapLabelValue : `${this.tapLabelValue} · ${money(tap + gift)}`)
        }
        // A free ticket can't go on a card, and a comp carries no products
        // and no donation.
        if (card + gift === 0) this.cardButtonTarget.disabled = true
        this.compButtonTarget.disabled = count === 0 || products > 0 || gift > 0
    }

    renderDonation(gift) {
        if (!this.hasDonationTarget) return
        const dollars = gift / 100
        this.donationWordsTarget.textContent = gift > 0 ? money(gift) : "None"
        this.donationButtonTargets.forEach((button) => {
            button.setAttribute("aria-pressed", !this.typingDonation && Number(button.dataset.amount) === dollars ? "true" : "false")
        })
        this.donationOtherButtonTarget.setAttribute("aria-pressed", this.typingDonation ? "true" : "false")
    }

    label(button, text) {
        const span = button.querySelector("span")
        if (span) span.textContent = text
    }
}
