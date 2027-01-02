import { Controller } from "@hotwired/stimulus"

// The Issue a gift certificate and Issue a batch windows: what each
// certificate is worth (an amount or a number of tickets: the field of the
// one not chosen goes quiet), and the line at the foot of the window that
// says what is about to be issued, with the words its front will carry:
// "40 certificates for 80 tickets. Each one says PROMOTIONAL and EXPIRES
// JUNE 30, 2027 on its front." The batch's button follows: "Issue 40
// certificates". How they go out opens the list of people for an email.
export default class extends Controller {
    static targets = ["kind", "amount", "tickets", "quantity", "expires", "summary", "submit", "delivery", "people"]
    static values = { batch: Boolean }

    connect() {
        this.refresh()
    }

    refresh() {
        const inTickets = this.kindTargets.find((radio) => radio.checked)?.value === "tickets"
        this.amountTarget.disabled = inTickets
        this.ticketsTarget.disabled = !inTickets
        if (this.hasPeopleTarget) {
            const byEmail = this.deliveryTargets.find((radio) => radio.checked)?.value === "email"
            this.peopleTarget.classList.toggle("hidden", !byEmail)
            if (this.hasQuantityTarget) this.quantityTarget.disabled = byEmail
        }

        const byEmail = this.hasPeopleTarget && !this.peopleTarget.classList.contains("hidden")
        const count = this.hasQuantityTarget ? (parseInt(this.quantityTarget.value, 10) || 0) : 1
        const expires = this.hasExpiresTarget ? this.expiresTarget.value.trim() : ""
        const front = expires && expires.toLowerCase() !== "never" ? `PROMOTIONAL and EXPIRES ${expires.toUpperCase()}` : "PROMOTIONAL"
        const books = "Nobody pays for a certificate, so nothing goes in your books until one is used, and then it's a discount on that order."
        let lead = ""
        if (this.batchValue && byEmail) {
            lead = "One certificate for each person on the list. "
        } else if (this.batchValue && count > 0) {
            const each = inTickets ? parseInt(this.ticketsTarget.value, 10) || 0 : parseFloat(this.amountTarget.value.replace(/[$,]/g, "")) || 0
            const total = inTickets
                ? `${count * each} ${count * each === 1 ? "ticket" : "tickets"}`
                : (count * each).toLocaleString("en-US", { style: "currency", currency: "USD" })
            lead = each > 0 ? `${count} ${count === 1 ? "certificate" : "certificates"} for ${total}. ` : ""
        }
        const says = this.batchValue ? `Each one says ${front} on its front. ` : `It says ${front} on its front. `
        if (this.hasSummaryTarget) this.summaryTarget.textContent = `${lead}${says}${books}`
        if (this.hasSubmitTarget && this.batchValue) {
            const words = byEmail || count <= 0 ? "Issue the certificates" : `Issue ${count} ${count === 1 ? "certificate" : "certificates"}`
            const label = this.submitTarget.querySelector("span") || this.submitTarget
            label.textContent = words
        }
    }
}
