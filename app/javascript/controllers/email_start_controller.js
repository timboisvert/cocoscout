import { Controller } from "@hotwired/stimulus"

// Newsletters → New email: the dates coming up, ticked to start an email.
// The kind and time filters hide rows without unticking them, the footer
// counts what is ticked, a suggestion ticks its date, and a template about
// one date opens with the first ticked date already chosen.
export default class extends Controller {
    static targets = ["row", "check", "kind", "within", "words", "button", "none", "key"]
    static values = { days: Number, kind: String }

    connect() {
        // "Everything coming up" is an empty number of days.
        this.days = this.hasDaysValue && this.daysValue > 0 ? this.daysValue : null
        this.kindValue = ""
        this.apply()
    }

    kind(event) {
        event.preventDefault()
        this.kindValue = event.currentTarget.dataset.kind || ""
        this.mark(this.kindTargets, event.currentTarget)
        this.apply()
    }

    within(event) {
        event.preventDefault()
        const days = parseInt(event.currentTarget.dataset.days, 10)
        this.days = Number.isNaN(days) ? null : days
        this.mark(this.withinTargets, event.currentTarget)
        this.apply()
    }

    // A suggestion: tick its date, and make sure the filters show it.
    suggest(event) {
        const row = this.rowTargets.find(r => r.dataset.showId === event.currentTarget.dataset.showId)
        if (!row) return
        if (!this.shows(row)) {
            this.kindValue = ""
            this.days = null
            this.mark(this.kindTargets, this.kindTargets.find(k => !k.dataset.kind))
            this.mark(this.withinTargets, this.withinTargets.find(w => !w.dataset.days))
        }
        row.querySelector("input[type=checkbox]").checked = true
        if (this.hasKeyTarget) this.keyTarget.value = event.currentTarget.dataset.key || ""
        this.apply()
        row.scrollIntoView({ behavior: "smooth", block: "center" })
    }

    // A template about one date starts on the first date ticked.
    pickDate(event) {
        const modal = document.getElementById(event.currentTarget.dataset.modalId)
        const select = modal?.querySelector("select[data-template-date='upcoming']")
        const ticked = this.checkTargets.find(check => check.checked)
        if (select && ticked && Array.from(select.options).some(o => o.value === ticked.value)) select.value = ticked.value
    }

    count() {
        const ticked = this.checkTargets.filter(check => check.checked)
        const hidden = ticked.filter(check => check.closest("[data-email-start-target='row']").classList.contains("hidden")).length
        const n = ticked.length
        let words = n === 0 ? "No dates ticked" : (n === 1 ? "1 date ticked" : `${n} dates ticked`)
        if (hidden > 0) words += hidden === n ? ", not shown with these filters" : `, ${hidden} of them not shown with these filters`
        if (this.hasWordsTarget) this.wordsTarget.textContent = words
        if (this.hasButtonTarget) {
            this.buttonTarget.disabled = n === 0
            const label = this.buttonTarget.querySelector("span") || this.buttonTarget
            label.textContent = n === 0 ? "Start the email with these" : (n === 1 ? "Start the email with this date" : `Start the email with these ${n}`)
        }
    }

    // --- private ---

    shows(row) {
        const kind = !this.kindValue || row.dataset.genre === this.kindValue
        const soon = this.days === null || parseInt(row.dataset.days, 10) <= this.days
        return kind && soon
    }

    apply() {
        let shown = 0
        this.rowTargets.forEach(row => {
            const show = this.shows(row)
            row.classList.toggle("hidden", !show)
            if (show) shown += 1
        })
        if (this.hasNoneTarget) this.noneTarget.classList.toggle("hidden", shown > 0)
        this.count()
    }

    // The filter bar's own look for the chosen one.
    mark(buttons, chosen) {
        buttons.forEach(button => {
            const on = button === chosen
            button.classList.toggle("bg-pink-500", on)
            button.classList.toggle("text-white", on)
            button.classList.toggle("bg-gray-100", !on)
            button.classList.toggle("text-gray-700", !on)
            button.classList.toggle("hover:bg-gray-200", !on)
        })
    }
}
