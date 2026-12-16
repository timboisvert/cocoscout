import { Controller } from "@hotwired/stimulus"

// Choosing a venue by name, in superadmin: opens the chosen one's address
// (data-venue-pick-visit-value), or puts its id in the form.
export default class extends Controller {
    static targets = ["query", "results", "id", "chosen"]
    static values = { url: String, visit: Boolean }

    find() {
        clearTimeout(this.waiting)
        this.idTarget.value = ""
        this.chosenTarget.textContent = ""
        const typed = this.queryTarget.value.trim()
        if (typed.length < 2) return this.resultsTarget.replaceChildren()
        this.waiting = setTimeout(() => this.ask(typed), 180)
    }

    async ask(typed) {
        const url = new URL(this.urlValue, location.origin)
        url.searchParams.set("q", typed)
        const response = await fetch(url, { headers: { Accept: "application/json" } })
        if (!response.ok || this.queryTarget.value.trim() !== typed) return
        const { venues } = await response.json()
        this.resultsTarget.replaceChildren(...(venues.length ? venues.map((venue) => this.row(venue)) : [this.none()]))
    }

    row(venue) {
        const row = document.createElement("button")
        row.type = "button"
        row.className = "w-full px-4 py-2.5 text-left hover:bg-pink-50 cursor-pointer"
        const name = Object.assign(document.createElement("span"), { className: "block text-[15px] font-semibold text-gray-900", textContent: venue.name })
        const address = Object.assign(document.createElement("span"), { className: "block text-[13px] text-gray-600", textContent: venue.address })
        row.append(name, address)
        row.addEventListener("click", () => this.choose(venue))
        return row
    }

    none() { return Object.assign(document.createElement("p"), { className: "px-4 py-3 text-sm text-gray-600", textContent: "No venue found." }) }

    choose(venue) {
        if (this.visitValue) return window.Turbo.visit(venue.path, { action: "replace" })
        this.idTarget.value = venue.id
        this.queryTarget.value = venue.name
        this.chosenTarget.textContent = venue.address
        this.resultsTarget.replaceChildren()
    }

    // Nothing chosen: the form stays.
    check(event) {
        if (this.idTarget.value) return
        event.preventDefault()
        this.chosenTarget.textContent = "Choose a venue from the list."
        this.queryTarget.focus()
    }
}
