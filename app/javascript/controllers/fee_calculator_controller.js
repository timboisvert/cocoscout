import { Controller } from "@hotwired/stimulus"

// What one course registration costs the student and leaves the
// organization, as the price is typed: the price, its tax, our fee and card
// processing (paid on top by the student, or absorbed by the organization).
// The same math as CoursePricing and TicketPricing on the server, which
// decide the real charge; this only previews it.
export default class extends Controller {
    static targets = ["priceInput", "breakdown", "zero", "course", "taxRow", "tax", "feesLabel", "fees", "total", "net", "taxNote"]

    static values = {
        feeMode: { type: String, default: "buyer" },
        taxBps: { type: Number, default: 0 },
        taxMode: { type: String, default: "added" },
        platformCents: { type: Number, default: 50 },
        // "50 cents", or "$1" on the Producer plan (CoursePricing.fee_words)
        platformWords: { type: String, default: "50 cents" },
        perMille: { type: Number, default: 29 },
        fixedCents: { type: Number, default: 30 }
    }

    connect() {
        this.calculate()
    }

    // A fee choice on the same form (Courses settings, a run's own choice).
    mode(event) {
        if (event.target.disabled || !event.target.checked) return
        this.feeModeValue = event.target.value
    }

    feeModeValueChanged() {
        this.calculate()
    }

    calculate() {
        if (!this.hasPriceInputTarget || !this.hasBreakdownTarget) return

        const price = Math.round((parseFloat(this.priceInputTarget.value) || 0) * 100)
        const typed = this.priceInputTarget.value.trim() !== ""
        this.breakdownTarget.classList.toggle("hidden", price <= 0)
        if (this.hasZeroTarget) this.zeroTarget.classList.toggle("hidden", !(typed && price === 0))
        if (price <= 0) return

        const quote = this.quote(price)
        this.courseTarget.textContent = this.money(quote.base)
        if (this.hasTaxRowTarget) this.taxRowTarget.classList.toggle("hidden", quote.tax === 0)
        if (this.hasTaxTarget) this.taxTarget.textContent = this.money(quote.tax)
        this.feesLabelTarget.textContent = this.feeModeValue === "buyer"
            ? `Our ${this.platformWordsValue} and card processing, added for the student`
            : `Our ${this.platformWordsValue} and card processing, out of your price`
        this.feesTarget.textContent = (this.feeModeValue === "buyer" ? "+" : "−") + this.money(quote.fees)
        this.totalTarget.textContent = this.money(quote.total)
        this.netTarget.textContent = this.money(quote.net - quote.tax)
        if (this.hasTaxNoteTarget) {
            this.taxNoteTarget.classList.toggle("hidden", quote.tax === 0)
            this.taxNoteTarget.textContent = `Plus ${this.money(quote.tax)} of tax, which is yours to send in.`
        }
    }

    quote(price) {
        let base = price
        let tax = 0
        if (this.taxBpsValue > 0) {
            if (this.taxModeValue === "included") {
                base = this.roundHalfUp(price * 10000, 10000 + this.taxBpsValue)
                tax = price - base
            } else {
                tax = this.roundHalfUp(price * this.taxBpsValue, 10000)
            }
        }
        const due = base + tax
        const total = this.feeModeValue === "buyer" ? this.grossUp(due + this.platformCentsValue) : due
        const processing = this.processing(total)
        return { base, tax, fees: this.platformCentsValue + processing, total, net: total - this.platformCentsValue - processing }
    }

    // Card processing on a charge, rounded half up.
    processing(total) {
        return Math.floor((total * this.perMilleValue + 500) / 1000) + this.fixedCentsValue
    }

    // The smallest charge that leaves exactly `needed` after processing.
    grossUp(needed) {
        let total = Math.floor(((needed + this.fixedCentsValue) * 1000) / (1000 - this.perMilleValue)) - 2
        while (total - this.processing(total) < needed) total += 1
        return total
    }

    roundHalfUp(numerator, denominator) {
        return Math.floor((2 * numerator + denominator) / (2 * denominator))
    }

    money(cents) {
        return "$" + (cents / 100).toFixed(2).replace(/\B(?=(\d{3})+(?!\d))/g, ",")
    }
}
