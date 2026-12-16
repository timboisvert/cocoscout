import { Controller } from "@hotwired/stimulus"

// Choosing a venue in the first setup (manage/producer_setup/_venue): the
// list under the search box, and the venue finder's window for a new one.
// What was chosen goes with the page's form; the server says its address and
// time zone. "setup-venue:chosen" carries that answer.
export default class extends Controller {
    static targets = ["search", "query", "results", "row", "newRow", "error", "chosen", "name", "address", "fields",
        "zone", "zoneLine", "zoneField", "zoneWords", "zoneFrom", "before", "after", "organization"]
    static values = { searchUrl: String, url: String, window: String }

    connect() {
        this.saved = (event) => this.settle(event.detail)
        this.window?.addEventListener("venue-finder:saved", this.saved)
    }

    disconnect() {
        this.window?.removeEventListener("venue-finder:saved", this.saved)
        clearTimeout(this.waiting)
    }

    get window() { return document.getElementById(this.windowValue) }

    type() {
        clearTimeout(this.waiting)
        this.showError("")
        const typed = this.queryTarget.value.trim()
        if (typed.length < 2) { this.typedFor = null; return this.showResults(false) }
        this.waiting = setTimeout(() => this.find(typed), 180)
    }

    async find(typed) {
        this.typedFor = typed
        const answer = await this.ask(`${this.searchUrlValue}?${new URLSearchParams({ q: typed, for: "setup" })}`)
        if (this.typedFor !== typed) return
        this.found = [...(answer?.venues || []), { newPlace: true }]
        this.resultsTarget.replaceChildren(...this.found.map((venue, index) => this.drawRow(venue, index)))
        this.highlight(0)
        this.showResults(true)
    }

    drawRow(venue, index) {
        const row = (venue.newPlace ? this.newRowTarget : this.rowTarget).content.firstElementChild.cloneNode(true)
        row.dataset.index = index
        row.id = `setup-venue-result-${index}`
        if (!venue.newPlace) {
            row.querySelector("[data-name]").textContent = venue.name
            row.querySelector("[data-address]").textContent = venue.address
        }
        return row
    }

    showResults(shown) {
        this.resultsTarget.classList.toggle("hidden", !shown)
        this.queryTarget.setAttribute("aria-expanded", shown)
    }

    highlight(index) {
        this.highlighted = index
        ;[...this.resultsTarget.children].forEach((row, at) => row.setAttribute("aria-selected", at === index))
        this.queryTarget.setAttribute("aria-activedescendant", `setup-venue-result-${index}`)
        this.resultsTarget.children[index]?.scrollIntoView({ block: "nearest" })
    }

    async keys(event) {
        const open = !this.resultsTarget.classList.contains("hidden")
        if (open && ["ArrowDown", "ArrowUp"].includes(event.key)) {
            event.preventDefault()
            this.highlight((this.highlighted + (event.key === "ArrowDown" ? 1 : -1) + this.found.length) % this.found.length)
        } else if (event.key === "Enter") {
            // Never the page's form: the venue isn't chosen yet.
            event.preventDefault()
            const typed = this.queryTarget.value.trim()
            if (typed.length < 2) return this.showError("Enter the name of the venue.")
            clearTimeout(this.waiting)
            if (this.typedFor !== typed || !open) await this.find(typed)
            this.pick(this.found[this.highlighted])
        }
    }

    choose(event) {
        this.pick(this.found[Number(event.currentTarget.dataset.index)])
    }

    async pick(venue) {
        if (!venue) return
        if (venue.newPlace) {
            return this.window.dispatchEvent(new CustomEvent("venue-finder:open", { detail: { newPlace: this.queryTarget.value.trim() } }))
        }
        const body = new FormData()
        body.append("venue_id", venue.id)
        const answer = await this.ask(this.urlValue, body)
        if (!answer || answer.errors) return this.showError(answer?.errors?.base || "Something went wrong. Please try again.")
        this.settle(answer)
    }

    settle(venue) {
        this.nameTarget.textContent = venue.name
        this.addressTarget.textContent = venue.address
        this.fieldsTarget.replaceChildren(...Object.entries(venue.fields).map(([name, value]) => {
            const field = document.createElement("input")
            Object.assign(field, { type: "hidden", name, value: value ?? "" })
            return field
        }))
        if (this.hasZoneTarget) {
            this.zoneTarget.value = venue.time_zone
            this.zoneWordsTarget.textContent = venue.time_zone_words
            this.zoneFromTarget.textContent = ", from your venue's address"
            this.zoneFieldTarget.classList.add("hidden")
            this.zoneLineTarget.classList.remove("hidden")
        }
        // The organization is named after the venue until they say otherwise.
        if (this.hasOrganizationTarget && (!this.organizationTarget.value.trim() || this.organizationTarget.value === this.named)) {
            this.organizationTarget.value = this.named = venue.name
        }
        this.showResults(false)
        this.showChosen(true)
        this.dispatch("chosen", { detail: venue })
    }

    change() {
        this.fieldsTarget.replaceChildren()
        this.showChosen(false)
        this.queryTarget.value = this.nameTarget.textContent.trim()
        this.named ||= this.hasOrganizationTarget && this.organizationTarget.value === this.queryTarget.value ? this.organizationTarget.value : undefined
        this.queryTarget.focus()
        this.queryTarget.select()
        this.dispatch("cleared")
    }

    showChosen(chosen) {
        this.searchTarget.classList.toggle("hidden", chosen)
        this.chosenTarget.classList.toggle("hidden", !chosen)
        this.beforeTargets.forEach((one) => one.classList.toggle("hidden", chosen))
        this.afterTargets.forEach((one) => one.classList.toggle("hidden", !chosen))
    }

    changeZone() {
        this.zoneLineTarget.classList.add("hidden")
        this.zoneFieldTarget.classList.remove("hidden")
        this.zoneTarget.focus()
    }

    showError(words) {
        this.errorTarget.textContent = words
        this.errorTarget.classList.toggle("hidden", !words)
        this.queryTarget.classList.toggle("!border-red-600", !!words)
    }

    async ask(url, body) {
        try {
            const response = await fetch(url, {
                method: body ? "POST" : "GET", body, credentials: "same-origin",
                headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
            })
            return response.ok || response.status === 422 ? await response.json() : null
        } catch {
            return null
        }
    }
}
