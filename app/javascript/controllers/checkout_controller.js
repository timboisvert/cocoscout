import { Controller } from "@hotwired/stimulus"

// Checkout, for a ticket order (TicketCheckoutsController) or a course
// registration (My::CourseCheckoutsController). Stripe's Payment Element is
// mounted before any PaymentIntent exists ("deferred" mode); on submit we
// send the buyer's details, the server creates the intent (or finishes a
// free order) and hands back its client secret, and Stripe confirms the
// payment and returns the buyer to the done page. Also counts down the
// ten-minute hold, and (given a holdKey) remembers the hold in the browser
// so going back to the show's page puts the tickets back
// (ticket_picker_controller).
export default class extends Controller {
    static targets = ["form", "payment", "paymentTitle", "error", "submit", "countdown", "summary",
                      "products", "productRow", "productCount", "productMinus", "productPlus",
                      "gift", "giftClosed", "giftOpen", "giftCode", "giftApply", "giftError",
                      "donation", "donationOther", "donationAmount", "donationError", "donationHint",
                      "pwyc", "pwycOther", "pwycAmount", "pwycError", "consent"]
    static values = {
        publishableKey: String,
        // The page's accent (PageColors#accent) for the card form; pink by default.
        accentColor: { type: String, default: "#ec4899" },
        // The checkout sheet's colors for Stripe's form (theme and
        // variables), over the defaults; empty elsewhere.
        appearance: { type: Object, default: {} },
        amount: Number,
        free: Boolean,
        // A course that approves each registration: the card is saved now
        // and charged on approval (CourseApproval), so Stripe sets it up
        // rather than taking a payment.
        saveCard: Boolean,
        // A season or pass paid over time (Ticketing::SeatPayments): the
        // card is charged today's payment and kept for the rest, so
        // Stripe's form is told the same as the payment will be.
        keepCard: Boolean,
        returnUrl: String,
        expiresAt: String,
        holdKey: String,
        token: String,
        itemsUrl: String,
        giftUrl: String,
        donationUrl: String,
        amountUrl: String
    }

    connect() {
        this.rememberHold()
        this.startCountdown()
        this.renderProducts()
        this.renderDonation()
        if (this.freeValue) return

        if (!window.Stripe || !this.publishableKeyValue) {
            this.showError("Card payments aren't available right now. Please try again later.")
            this.submitTarget.disabled = true
            return
        }
        this.stripe = window.Stripe(this.publishableKeyValue)
        this.elements = this.stripe.elements({
            ...(this.saveCardValue ? { mode: "setup" } : { mode: "payment", amount: this.amountValue }),
            ...(this.keepCardValue ? { setupFutureUsage: "off_session" } : {}),
            currency: "usd",
            appearance: {
                theme: this.appearanceValue.theme || "stripe",
                variables: { colorPrimary: this.accentColorValue, borderRadius: "8px", fontFamily: "Inter, system-ui, sans-serif", ...(this.appearanceValue.variables || {}) }
            }
        })
        this.elements.create("payment", { layout: "tabs" }).mount(this.paymentTarget)
    }

    disconnect() {
        clearInterval(this.timer)
    }

    // A season's box, "Save my card to renew next season with one button":
    // checked, the card is kept as it pays.
    keepCard(event) {
        if (!this.elements) return
        this.elements.update({ setupFutureUsage: (event.currentTarget.checked || this.keepCardValue) ? "off_session" : null })
    }

    rememberHold() {
        if (!this.holdKeyValue || !this.tokenValue) return
        try {
            window.localStorage.setItem(this.holdKeyValue, this.tokenValue)
        } catch (_e) {
            // Private windows can refuse storage; checkout works without it.
        }
    }

    async submit(event) {
        event.preventDefault()
        this.hideError()
        this.busy(true)

        try {
            if (!this.freeValue) {
                const { error } = await this.elements.submit()
                if (error) return this.fail(error.message)
            }

            const response = await fetch(this.formTarget.action, {
                method: "POST",
                headers: { "Accept": "application/json", "X-CSRF-Token": this.csrfToken() },
                body: new FormData(this.formTarget)
            })
            const data = await response.json()
            if (data.error) return this.fail(data.error)
            if (data.redirect) return window.location.assign(data.redirect)

            // Stripe leaves the page only for a payment method that needs to
            // (a wallet or pay-later site). A card is confirmed here, and the
            // buyer goes on to their tickets from this page. That matters in
            // an embed: Stripe's own redirect moves the whole tab, off the
            // organization's site, instead of this frame.
            const confirm = this.saveCardValue ? this.stripe.confirmSetup : this.stripe.confirmPayment
            const { error } = await confirm.call(this.stripe, {
                elements: this.elements,
                clientSecret: data.client_secret,
                confirmParams: { return_url: this.returnUrlValue },
                redirect: "if_required"
            })
            if (error) return this.fail(error.message)
            window.location.assign(this.returnUrlValue)
        } catch (_e) {
            this.fail("Something went wrong. Please try again.")
        }
    }

    // Products (a bottle for the table): − / + per product. Each change is
    // saved to the hold straight away, and the summary, the total and the
    // amount Stripe will charge follow. A total that goes from free to paid
    // (or back) needs the payment box, so the page reloads for that.
    moreProducts(event) {
        this.stepProduct(event, 1)
    }

    fewerProducts(event) {
        this.stepProduct(event, -1)
    }

    stepProduct(event, by) {
        const row = event.currentTarget.closest("[data-checkout-target='productRow']")
        const count = row.querySelector("[data-checkout-target='productCount']")
        const max = Number(row.dataset.max)
        count.textContent = Math.min(max, Math.max(0, Number(count.textContent) + by))
        this.renderProducts()
        clearTimeout(this.itemsTimer)
        this.itemsTimer = setTimeout(() => this.saveProducts(), 350)
    }

    renderProducts() {
        this.productRowTargets.forEach((row) => {
            const n = Number(row.querySelector("[data-checkout-target='productCount']").textContent)
            row.querySelector("[data-checkout-target='productMinus']").disabled = n === 0
            row.querySelector("[data-checkout-target='productPlus']").disabled = n >= Number(row.dataset.max)
        })
    }

    async saveProducts() {
        if (!this.itemsUrlValue) return
        // Products and deals on another show share the steppers; each row
        // says which it is.
        const products = {}
        const deals = {}
        this.productRowTargets.forEach((row) => {
            const count = Number(row.querySelector("[data-checkout-target='productCount']").textContent)
            if (row.dataset.kind === "deal") deals[row.dataset.offerId] = count
            else products[row.dataset.productId] = count
        })
        this.hideError()
        this.busy(true)
        try {
            const response = await fetch(this.itemsUrlValue, {
                method: "PATCH",
                headers: { "Content-Type": "application/json", "Accept": "application/json", "X-CSRF-Token": this.csrfToken() },
                body: JSON.stringify(Object.keys(deals).length ? { products, deals } : { products })
            })
            const data = await response.json()
            if (data.error) return this.fail(data.error)
            this.applyState(data)
        } catch (_e) {
            this.fail("Couldn't save that. Please try again.")
        }
    }

    // The order changed on the server (products, a gift certificate): the
    // summary, the amount the card pays (card_cents: the total less what a
    // certificate covers), Stripe's amount and the button follow. Going from
    // nothing-to-pay to paying (or back) needs the payment box, so the page
    // reloads for that. A certificate coming on or off also renames the
    // Payment heading.
    applyState(data) {
        const cents = data.card_cents ?? data.total_cents
        if (this.hasSummaryTarget) this.summaryTarget.innerHTML = data.summary_html
        // A monthly donation's box names the amount: it comes back unchecked.
        if (this.hasConsentTarget && data.consent_html) this.consentTarget.innerHTML = data.consent_html
        const wasFree = this.amountValue === 0
        this.amountValue = cents
        if (wasFree !== (cents === 0)) return window.location.reload()
        if (this.elements) this.elements.update({ amount: cents })
        if (this.hasPaymentTitleTarget && data.card_cents !== undefined && data.card_cents !== data.total_cents) {
            this.paymentTitleTarget.textContent = `Pay the rest · $${(cents / 100).toFixed(2)}`
        } else if (this.hasPaymentTitleTarget) {
            this.paymentTitleTarget.textContent = "Payment"
        }
        this.relabelSubmit(cents)
        this.busy(false)
    }

    // The Donation box (TicketCheckoutsController#donation): an amount, the
    // answer to "cover the fees?", "No donation today", or starting over.
    // Every choice is saved at once and the box is drawn again from the
    // server, with the summary and the total. While a choice is still to be
    // made (the wrapper's data-waiting says which) the button waits.
    donate(event) {
        const button = event.currentTarget
        const body = { amount: button.dataset.amount }
        if (button.dataset.covered !== undefined) body.covered = button.dataset.covered === "1"
        this.saveDonation(body)
    }

    otherDonation() {
        this.donationOtherTarget.classList.remove("hidden")
        this.donationAmountTarget.focus()
    }

    // Enter in the amount box adds the donation; it never pays.
    typedDonation(event) {
        event.preventDefault()
        const amount = this.donationAmountTarget.value.trim()
        if (!amount) return this.donationFail("Type an amount in whole dollars.")
        this.saveDonation({ amount })
    }

    declineDonation() {
        this.saveDonation({ decline: true })
    }

    clearDonation() {
        this.saveDonation({ clear: true })
    }

    async saveDonation(body) {
        if (!this.donationUrlValue) return
        this.hideError()
        this.busy(true)
        try {
            const response = await fetch(this.donationUrlValue, {
                method: "PATCH",
                headers: { "Content-Type": "application/json", "Accept": "application/json", "X-CSRF-Token": this.csrfToken() },
                body: JSON.stringify(body)
            })
            const data = await response.json()
            if (data.error) return this.donationFail(data.error)
            this.donationTarget.innerHTML = data.donation_html
            this.donationTarget.dataset.waiting = data.donation_waiting || ""
            this.applyState(data)
        } catch (_e) {
            this.donationFail("Couldn't save that. Please try again.")
        }
    }

    donationFail(message) {
        if (this.hasDonationErrorTarget) {
            this.donationErrorTarget.textContent = message
            this.donationErrorTarget.classList.remove("hidden")
        } else {
            this.showError(message)
        }
        this.busy(false)
    }

    // The Pay what you can box (TicketCheckoutsController#amount): an amount
    // for each ticket, then (when the organization passes fees on) one of
    // the two fee buttons. Saved at once; the box comes back from the server.
    choosePwyc(event) {
        this.savePwyc({ amount: event.currentTarget.dataset.amount })
    }

    otherPwyc() {
        this.pwycOtherTarget.classList.remove("hidden")
        this.pwycAmountTarget.focus()
    }

    // Enter in the amount box chooses the amount; it never pays.
    typedPwyc(event) {
        event.preventDefault()
        const amount = this.pwycAmountTarget.value.trim()
        if (!amount) return this.pwycFail("Enter an amount, like 15 or 15.50.")
        this.savePwyc({ amount })
    }

    // "Change amount": the amounts come back; the one chosen stands until another is.
    changePwyc() {
        this.savePwyc({ change: true })
    }

    coverPwyc(event) {
        this.savePwyc({ covered: event.currentTarget.dataset.covered === "1" })
    }

    async savePwyc(body) {
        if (!this.amountUrlValue) return
        this.hideError()
        this.busy(true)
        try {
            const response = await fetch(this.amountUrlValue, {
                method: "PATCH",
                headers: { "Content-Type": "application/json", "Accept": "application/json", "X-CSRF-Token": this.csrfToken() },
                body: JSON.stringify(body)
            })
            const data = await response.json()
            if (data.error) return this.pwycFail(data.error)
            this.pwycTarget.innerHTML = data.pwyc_html
            this.pwycTarget.dataset.waiting = data.pwyc_waiting || ""
            if (this.hasDonationTarget && data.donation_html) this.donationTarget.innerHTML = data.donation_html
            this.applyState(data)
        } catch (_e) {
            this.pwycFail("Couldn't save that. Please try again.")
        }
    }

    pwycFail(message) {
        if (this.hasPwycErrorTarget) {
            this.pwycErrorTarget.textContent = message
            this.pwycErrorTarget.classList.remove("hidden")
        } else {
            this.showError(message)
        }
        this.busy(false)
    }

    // What the page still waits for ("" when nothing): the Pay what you can
    // box first, then the donation box.
    donationWaiting() {
        const pwyc = this.hasPwycTarget ? (this.pwycTarget.dataset.waiting || "") : ""
        return pwyc || (this.hasDonationTarget ? (this.donationTarget.dataset.waiting || "") : "")
    }

    renderDonation() {
        const waiting = this.donationWaiting()
        if (this.hasDonationHintTarget) {
            this.donationHintTarget.textContent = waiting
            this.donationHintTarget.classList.toggle("hidden", !waiting)
        }
        if (this.hasSubmitTarget) this.submitTarget.disabled = Boolean(waiting)
    }

    // A gift certificate (TicketCheckoutsController#apply_gift_certificate):
    // "Have a gift certificate?" opens the code field; Apply sends the code;
    // Remove (in the summary) takes it off again.
    openGift(event) {
        event?.preventDefault()
        this.giftClosedTarget.classList.add("hidden")
        this.giftOpenTarget.classList.remove("hidden")
        this.giftCodeTarget.focus()
    }

    async applyGift(event) {
        event?.preventDefault()
        const code = this.giftCodeTarget.value.trim()
        if (!code) return this.giftFail("Type the code from the certificate.")
        await this.sendGift("POST", { code })
    }

    // A certificate waiting under the signed-in buyer's email: no code to type.
    async useGift(event) {
        event?.preventDefault()
        this.giftCodeTarget.value = event.currentTarget.dataset.code
        this.giftClosedTarget.classList.add("hidden")
        this.giftOpenTarget.classList.remove("hidden")
        await this.sendGift("POST", { code: this.giftCodeTarget.value })
    }

    async removeGift(event) {
        event?.preventDefault()
        await this.sendGift("DELETE")
    }

    async sendGift(method, body) {
        if (!this.giftUrlValue) return
        this.hideError()
        this.giftError(null)
        this.busy(true)
        if (this.hasGiftApplyTarget) this.giftApplyTarget.disabled = true
        try {
            const response = await fetch(this.giftUrlValue, {
                method,
                headers: { "Content-Type": "application/json", "Accept": "application/json", "X-CSRF-Token": this.csrfToken() },
                body: body ? JSON.stringify(body) : undefined
            })
            const data = await response.json()
            if (data.error) return this.giftFail(data.error)
            if (method === "POST") {
                // Applied: the summary shows it; the field goes away.
                this.giftOpenTarget.classList.add("hidden")
                this.giftClosedTarget.classList.add("hidden")
            } else {
                this.giftCodeTarget.value = ""
                this.giftClosedTarget.classList.remove("hidden")
            }
            this.applyState(data)
        } catch (_e) {
            this.giftFail("Couldn't check that code. Please try again.")
        } finally {
            if (this.hasGiftApplyTarget) this.giftApplyTarget.disabled = false
        }
    }

    giftFail(message) {
        this.giftError(message)
        this.busy(false)
    }

    giftError(message) {
        if (!this.hasGiftErrorTarget) return
        this.giftErrorTarget.textContent = message || ""
        this.giftErrorTarget.classList.toggle("hidden", !message)
    }

    relabelSubmit(cents) {
        const span = this.submitTarget.querySelector("span") || this.submitTarget
        const prefix = this.submitTarget.dataset.payPrefix
        if (prefix === undefined || prefix === "") return
        span.textContent = `${prefix}$${(cents / 100).toFixed(2)}${this.submitTarget.dataset.paySuffix || ""}`
    }

    startCountdown() {
        if (!this.expiresAtValue || !this.hasCountdownTarget) return

        const expiresAt = new Date(this.expiresAtValue).getTime()
        const tick = () => {
            const left = Math.max(0, Math.floor((expiresAt - Date.now()) / 1000))
            if (left === 0) {
                clearInterval(this.timer)
                this.countdownTarget.textContent = "Your hold ran out."
                this.submitTarget.disabled = true
                window.location.reload()
                return
            }
            const minutes = Math.floor(left / 60)
            const seconds = String(left % 60).padStart(2, "0")
            this.countdownTarget.textContent = `Held for you for ${minutes}:${seconds}`
        }
        tick()
        this.timer = setInterval(tick, 1000)
    }

    fail(message) {
        this.showError(message)
        this.busy(false)
    }

    // Off again, the button still waits for a donation choice not made yet.
    busy(on) {
        this.submitTarget.disabled = on || Boolean(this.donationWaiting())
        this.submitTarget.classList.toggle("opacity-60", on)
        if (!on) this.renderDonation()
    }

    showError(message) {
        this.errorTarget.textContent = message
        this.errorTarget.classList.remove("hidden")
    }

    hideError() {
        this.errorTarget.classList.add("hidden")
    }

    csrfToken() {
        return document.querySelector('meta[name="csrf-token"]')?.content || ""
    }
}
