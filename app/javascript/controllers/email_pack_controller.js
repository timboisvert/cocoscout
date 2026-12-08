import { Controller } from "@hotwired/stimulus"

// Purchase email credits (manage/email_packs/_window), as a window or drawn
// in the Email credits page. Keeps the
// button and the picture of what is left in step with the size chosen: the
// bar's dark part is what the organization has now, its light part what the
// purchase adds, and, opened from a send, a mark shows where that email
// ends. When the window takes a card (the first purchase, or "Use another
// card"), it pays with it in the page: the server starts the payment, the
// card form confirms it, and the page goes on to the address that adds the
// email credits. With a kept card, or on the monthly bill, the form posts
// as it is.
//
// The card field loads when it is first shown: at once when the purchase is
// drawn in the page or the window starts open, and otherwise when the
// window (the window value is its id) is opened.
export default class extends Controller {
    static targets = ["form", "size", "pay", "card", "kept", "fresh", "error",
        "meter", "haveBar", "addBar", "mark", "afterNumber", "addNumber", "afterSend"]
    static values = { mode: String, publishableKey: String, intentUrl: String, doneUrl: String, window: String }

    connect() {
        this.sizeChanged()
        const frame = this.windowValue ? document.getElementById(this.windowValue) : null
        if (!frame || !frame.classList.contains("hidden")) return this.cardShown()
        this.watcher = new MutationObserver(() => {
            if (!frame.classList.contains("hidden")) this.cardShown()
        })
        this.watcher.observe(frame, { attributes: true, attributeFilter: ["class"] })
    }

    disconnect() {
        this.watcher?.disconnect()
    }

    cardShown() {
        if (this.modeValue === "new") this.mountCard()
    }

    get chosen() {
        return this.sizeTargets.find((input) => input.checked) || this.sizeTargets[0]
    }

    sizeChanged() {
        const size = this.chosen
        if (!size) return
        const emails = Number(size.dataset.emails)
        const label = this.modeValue === "bill" ? `Add ${emails.toLocaleString("en-US")} email credits` : `Pay ${size.dataset.price}`
        if (this.hasPayTarget) (this.payTarget.querySelector("span") || this.payTarget).textContent = label
        this.drawMeter(emails)
    }

    // The same sums the page drew with, for the size now chosen.
    drawMeter(emails) {
        if (!this.hasMeterTarget) return
        const count = (number) => number.toLocaleString("en-US")
        const left = Number(this.meterTarget.dataset.left)
        const sending = Number(this.meterTarget.dataset.sending)
        const scale = Math.max(left + emails, sending, 1)
        const share = (part) => (part === 0 ? 0 : Math.max((part * 100) / scale, 1.5))

        if (this.hasHaveBarTarget) this.haveBarTarget.style.width = `${share(left)}%`
        if (this.hasAddBarTarget) this.addBarTarget.style.width = `${share(emails)}%`
        if (this.hasMarkTarget) this.markTarget.style.left = `${Math.min(Math.max((sending * 100) / scale, 0.5), 99.5)}%`
        if (this.hasAfterNumberTarget) this.afterNumberTarget.textContent = count(left + emails)
        if (this.hasAddNumberTarget) this.addNumberTarget.textContent = count(emails)
        if (this.hasAfterSendTarget) {
            const after = left + emails - sending
            this.afterSendTarget.textContent = after >= 0
                ? `After this email sends, you will have ${count(after)} email ${after === 1 ? "credit" : "credits"} left.`
                : `This email needs ${count(-after)} more email ${after === -1 ? "credit" : "credits"} than this adds.`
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
