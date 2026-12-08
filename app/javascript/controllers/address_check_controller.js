import { Controller } from "@hotwired/stimulus"

// The window that changes a ticket page's address (manage/ticket_pages).
// As the address is typed it is tidied (lowercase, dashes for anything
// else) and the server is asked whether the page can have it; the line
// under the field says so, and Save is offered only for an address that is
// free and not the one it has now. "Use <suggestion>" puts a suggested
// address in the field. The server checks again when it saves.
export default class extends Controller {
    static targets = ["input", "status", "save"]
    static values = { url: String, current: String, host: String }

    connect() {
        this.check()
    }

    disconnect() {
        clearTimeout(this.timer)
    }

    typed() {
        const tidy = this.inputTarget.value.toLowerCase().replace(/[^a-z0-9-]+/g, "-").replace(/-{2,}/g, "-").replace(/^-+/, "")
        if (tidy !== this.inputTarget.value) this.inputTarget.value = tidy
        this.saveTarget.disabled = true
        clearTimeout(this.timer)
        this.timer = setTimeout(() => this.check(), 250)
    }

    use(event) {
        this.inputTarget.value = event.currentTarget.dataset.address
        this.inputTarget.focus()
        this.check()
    }

    async check() {
        const wanted = this.inputTarget.value.trim()
        if (wanted === this.currentValue) return this.say("This is the address your page has now.", "plain", false)
        // Nothing to say about an address that is still being typed.
        if (!wanted || wanted.endsWith("-")) return this.say("", "plain", false)

        const asked = (this.asked = wanted)
        try {
            const response = await fetch(`${this.urlValue}?address=${encodeURIComponent(wanted)}`, { headers: { Accept: "application/json" } })
            const answer = await response.json()
            if (asked !== this.asked) return
            if (answer.free) this.say(`${this.hostValue}${answer.address} is free.`, "free", true)
            else this.say(answer.message, "taken", false)
        } catch (error) {
            // The server checks again when it saves, so Save stays offered.
            if (asked === this.asked) this.say("", "plain", true)
        }
    }

    say(words, kind, canSave) {
        this.statusTarget.textContent = words
        this.statusTarget.classList.toggle("text-green-700", kind === "free")
        this.statusTarget.classList.toggle("text-amber-800", kind === "taken")
        this.statusTarget.classList.toggle("text-gray-600", kind === "plain")
        this.saveTarget.disabled = !canSave
    }
}
