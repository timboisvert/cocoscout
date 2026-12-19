import { Controller } from "@hotwired/stimulus"

// A window to search a long list and tick (1.5.3): talent pools, What they
// do. Only what's ticked is listed until something is typed; typing lists
// what matches. What's ticked also shows under the list as chips. When
// the words typed match nothing exactly and the list can grow, a button adds
// them as a new entry, ticked.
export default class extends Controller {
    static targets = ["query", "row", "none", "chips", "add", "addLabel", "list"]
    static values = { addName: String }

    connect() { this.filter(); this.draw() }

    filter() {
        const words = this.queryTarget.value.trim().toLowerCase()
        let shown = 0
        let exact = false
        this.rowTargets.forEach(row => {
            const name = row.dataset.name
            const match = words ? name.includes(words) : row.querySelector("input[type=checkbox]")?.checked
            row.hidden = !match
            if (match) shown++
            if (name === words) exact = true
        })
        if (this.hasNoneTarget) this.noneTarget.hidden = shown > 0 || !words
        this.listTarget.hidden = shown === 0 && !words
        if (this.hasAddTarget) {
            this.addTarget.hidden = !words || exact
            if (this.hasAddLabelTarget) this.addLabelTarget.textContent = `Add “${this.queryTarget.value.trim()}” to the organization’s list`
        }
    }

    // The new entry, ticked, at the top of the list.
    add(event) {
        event.preventDefault()
        const words = this.queryTarget.value.trim()
        if (!words || !this.addNameValue) return
        const first = this.rowTargets[0]
        const row = first ? first.cloneNode(true) : null
        if (!row) return
        const box = row.querySelector("input[type=checkbox]")
        box.name = this.addNameValue
        box.value = words
        box.checked = true
        box.disabled = false
        row.dataset.name = words.toLowerCase()
        row.querySelector("[data-tick-label]").textContent = words
        const meta = row.querySelector("[data-tick-meta]")
        if (meta) meta.textContent = "New"
        this.listTarget.prepend(row)
        this.queryTarget.value = ""
        this.filter()
        this.draw()
    }

    draw() {
        const chosen = this.rowTargets.filter(row => row.querySelector("input[type=checkbox]")?.checked)
        this.chipsTarget.replaceChildren(...chosen.map(row => {
            const chip = document.createElement("span")
            chip.className = "inline-flex items-center min-h-8 px-3 rounded-full border border-pink-500 bg-pink-50 text-[13px] font-medium text-pink-800"
            chip.textContent = row.querySelector("[data-tick-label]").textContent
            return chip
        }))
        if (!chosen.length) {
            const none = document.createElement("span")
            none.className = "text-sm text-gray-600"
            none.textContent = "None yet."
            this.chipsTarget.replaceChildren(none)
        }
    }
}
