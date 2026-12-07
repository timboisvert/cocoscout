import { Controller } from "@hotwired/stimulus"

// The Buy emails window (manage/email_packs/_window). Keeps the button and
// the "you will have" line in step with the size chosen, and, when the
// window takes a card (the first pack, or "Use another card"), pays with it
// in the page: the server starts the payment, the card form confirms it,
// and the page goes on to the address that adds the pack. With a kept card,
// or on the monthly bill, the form posts as it is.
export default class extends Controller {
    static targets = ["form", "size", "pay", "card", "kept", "fresh", "error", "after"]
    static values = { mode: String, publishableKey: String, intentUrl: String, doneUrl: String }

    connect() {
        this.sizeChanged()
        if (this.modeValue === "new") this.mountCard()
    }

    get chosen() {
        return this.sizeTargets.find((input) => input.checked) || this.sizeTargets[0]
    }

    sizeChanged() {
        const size = this.chosen
        if (!size) return
        const emails = Number(size.dataset.emails)
        const label = this.modeValue === "bill" ? `Add ${emails.toLocaleString("en-US")} emails` : `Pay ${size.dataset.price}`
        if (this.hasPayTarget) (this.payTarget.querySelector("span") || this.payTarget).textContent = label
        if (this.hasAfterTarget) {
            const left = Number(this.afterTarget.dataset.left)
            const words = this.afterTarget.textContent.trim().replace(/With this pack you will have [\d,]+\./, "").trim()
            this.afterTarget.textContent = `${words} With this pack you will have ${(left + emails).toLocaleString("en-US")}.`
        }
    }

    // "Use another card": the window takes a card, as it did the first time.
    useAnother() {
        this.modeValue = "new"
        if (this.hasKeptTarget) this.keptTarget.classList.add("hidden")
        if (this.hasFreshTarget) this.freshTarget.classList.remove("hidden")
        this.mountCard()
    }

    async mountCard() {
        if (this.cardElement || !this.hasCardTarget) return
        try {
            await this.loadStripe()
        } catch (error) {
            return this.showError("Card payments aren't available right now. Please try again later.")
        }
        if (!window.Stripe || !this.publishableKeyValue) {
            return this.showError("Card payments aren't available right now. Please try again later.")
        }
        this.stripe = window.Stripe(this.publishableKeyValue)
        this.cardElement = this.stripe.elements().create("card", {
            style: { base: { fontSize: "15px", fontFamily: "Inter, system-ui, sans-serif", color: "#111827" } }
        })
        this.cardElement.mount(this.cardTarget)
    }

    loadStripe() {
        if (window.Stripe) return Promise.resolve()
        return new Promise((resolve, reject) => {
            const script = document.createElement("script")
            script.src = "https://js.stripe.com/v3/"
            script.onload = resolve
            script.onerror = reject
            document.head.appendChild(script)
        })
    }

    async submit(event) {
        if (this.modeValue !== "new") return
        event.preventDefault()
        if (this.paying) return
        if (!this.stripe || !this.cardElement) return this.showError("Card payments aren't available right now. Please try again later.")

        this.paying = true
        this.clearError()
        if (this.hasPayTarget) this.payTarget.disabled = true
        try {
            const data = new FormData(this.formTarget)
            const response = await fetch(this.intentUrlValue, {
                method: "POST",
                headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "", Accept: "application/json" },
                body: data
            })
            const started = await response.json()
            if (!response.ok || !started.client_secret) throw new Error(started.error || "We couldn't start the payment. Please try again.")

            const result = await this.stripe.confirmCardPayment(started.client_secret, { payment_method: { card: this.cardElement } })
            if (result.error) throw new Error(result.error.message || "The card was declined. Nothing was charged.")

            const done = new URL(this.doneUrlValue, window.location.origin)
            done.searchParams.set("payment_intent", started.id)
            for (const name of ["email_id", "return_to"]) {
                if (data.get(name)) done.searchParams.set(name, data.get(name))
            }
            window.location.href = done.toString()
        } catch (error) {
            this.showError(error.message)
            this.paying = false
            if (this.hasPayTarget) this.payTarget.disabled = false
        }
    }

    showError(message) {
        if (!this.hasErrorTarget) return
        this.errorTarget.textContent = message
        this.errorTarget.classList.remove("hidden")
    }

    clearError() {
        if (!this.hasErrorTarget) return
        this.errorTarget.textContent = ""
        this.errorTarget.classList.add("hidden")
    }
}
