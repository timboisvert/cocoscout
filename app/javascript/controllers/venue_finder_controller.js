import { Controller } from "@hotwired/stimulus"

// Adding a place (shared/_venue_finder): choose a venue by name, or enter a
// new one, whose address is corrected and compared with what is already
// there. `choice` is what was settled on: { venue } for one in the list, or
// { place, different } for a new one. The last step sends it with its own
// fields, and "venue-finder:saved" says what came back.
export default class extends Controller {
    static targets = ["step", "search", "query", "results", "resultTemplate", "pin", "plus", "error", "place", "corrected", "same", "sameWords", "sameTemplate",
        "last", "chosen", "chosenName", "chosenAddress", "withVenue", "rooms", "roomTemplate", "asked", "askedWords"]
    static values = { searchUrl: String, checkUrl: String, saveUrl: String, for: String, first: String, direct: Boolean }

    connect() {
        this.saveUrl = this.saveUrlValue
        this.openHandler = (event) => this.openWindow(event.detail)
        this.element.addEventListener("venue-finder:open", this.openHandler)
        this.escape = (event) => { if (event.key === "Escape" && !this.element.classList.contains("hidden")) { event.stopPropagation(); this.close() } }
        document.addEventListener("keydown", this.escape)
    }

    disconnect() {
        this.element.removeEventListener("venue-finder:open", this.openHandler)
        document.removeEventListener("keydown", this.escape)
        clearTimeout(this.waiting)
    }

    // ---- the window ----

    // change: { url, title, save, venue, fields } fills it in, to change
    // something added before.
    // { newPlace: "The Little Room" } opens it at a new venue's address, for a
    // page that has its own search (setup_venue_controller).
    openWindow(change) {
        const newPlace = change?.newPlace
        if (newPlace !== undefined) change = null
        this.openedBy = document.activeElement
        this.reset()
        this.saveUrl = change?.url || this.saveUrlValue
        this.method = change ? "PATCH" : "POST"
        const last = this.stepTargets.find((step) => step.dataset.step === "last")
        last.querySelector("h3").textContent = change?.title || last.dataset.title
        const main = last.querySelector("[data-main]")
        main.dataset.words ||= main.textContent.trim()
        main.textContent = change?.save || main.dataset.words
        if (change) {
            this.choice = { venue: change.venue }
            this.showChosen()
            this.drawRooms(change.venue.rooms || [])
            Object.entries(change.fields).forEach(([name, value]) => { this.lastTarget.querySelector(`[name="${name}"]`).value = value || "" })
            this.element.dispatchEvent(new CustomEvent("venue-finder:filled", { bubbles: true }))
        }
        this.element.classList.remove("hidden")
        if (newPlace !== undefined) { this.at = null; return this.enterNew(newPlace) }
        this.go(this.firstValue)
    }

    close() {
        this.element.classList.add("hidden")
        this.openedBy?.focus?.()
    }

    backdrop(event) { if (event.target === this.element) this.close() }

    reset() {
        this.element.querySelectorAll("input, textarea, select").forEach((field) => {
            if (field.type === "checkbox" || field.type === "radio") field.checked = field.defaultChecked
            else if (field.tagName === "SELECT") field.selectedIndex = 0
            else field.value = field.defaultValue
        })
        this.choice = null
        this.found = []
        this.trail = []
        this.clearErrors()
        this.showResults(false)
        this.showChosen()
        this.element.dispatchEvent(new CustomEvent("venue-finder:reset", { bubbles: true }))
    }

    go(name) {
        if (this.at && this.at !== name) this.trail.push(this.at)
        this.show(name)
    }

    back() { this.directValue && !this.trail.length ? this.close() : this.show(this.trail.pop() || this.firstValue) }

    show(name) {
        this.at = name
        this.stepTargets.forEach((step) => step.classList.toggle("hidden", step.dataset.step !== name))
        this.current.closest("[role=dialog]")?.setAttribute("aria-labelledby", `${this.element.id}-${name}-title`)
        // A phone's keyboard covers half the window: it comes up when they tap a field.
        if (window.matchMedia("(min-width: 640px)").matches || name === "search") {
            // The first thing still to fill in: the date, once the show and its venue are there.
            const fields = [...this.current.querySelectorAll("input, textarea, select")].filter((one) => one.offsetParent)
            const field = fields.find((one) => ["checkbox", "radio"].includes(one.type) || !one.value) || fields[0]
            ;(field?.type === "radio" ? this.current.querySelector("input:checked") : field)?.focus({ preventScroll: true })
        }
    }

    get current() { return this.stepTargets.find((step) => step.dataset.step === this.at) }

    // Enter does what the pink button does.
    enter(event) {
        if (event.key !== "Enter" || event.defaultPrevented || ["BUTTON", "TEXTAREA", "A"].includes(event.target.tagName)) return
        event.preventDefault()
        this.current.querySelector("[data-main]")?.click()
    }

    // ---- by name ----

    type() {
        clearTimeout(this.waiting)
        this.clearErrors("venue")
        const typed = this.queryTarget.value.trim()
        if (typed.length < 2) { this.typedFor = null; return this.showResults(false) }
        this.waiting = setTimeout(() => this.find(typed), 180)
    }

    async find(typed) {
        this.typedFor = typed
        const answer = await this.ask(`${this.searchUrlValue}?${new URLSearchParams({ q: typed, for: this.forValue })}`)
        if (this.typedFor !== typed || this.at !== this.firstValue) return
        this.found = [...(answer?.venues || []), { name: `Add “${typed}” as a new venue`, address: "If it isn’t in the list, enter its address.", newPlace: true }]
        this.resultsTarget.replaceChildren(...this.found.map((venue, index) => this.row(venue, index)))
        this.highlight(0)
        this.showResults(true)
    }

    row(venue, index) {
        const row = this.resultTemplateTarget.content.firstElementChild.cloneNode(true)
        row.dataset.index = index
        row.id = `${this.element.id}-result-${index}`
        row.querySelector("[data-icon]").append((venue.newPlace ? this.plusTarget : this.pinTarget).content.cloneNode(true))
        row.querySelector("[data-name]").textContent = venue.name
        row.querySelector("[data-address]").textContent = venue.address
        row.querySelector("[data-added]").classList.toggle("hidden", !venue.location_id)
        return row
    }

    showResults(shown) {
        if (!this.hasResultsTarget) return
        this.resultsTarget.classList.toggle("hidden", !shown)
        this.queryTarget.setAttribute("aria-expanded", shown)
    }

    highlight(index) {
        this.highlighted = index
        ;[...this.resultsTarget.children].forEach((row, at) => row.setAttribute("aria-selected", at === index))
        this.queryTarget.setAttribute("aria-activedescendant", `${this.element.id}-result-${index}`)
        this.resultsTarget.children[index]?.scrollIntoView({ block: "nearest" })
    }

    keys(event) {
        const open = !this.resultsTarget.classList.contains("hidden")
        if (open && ["ArrowDown", "ArrowUp"].includes(event.key)) {
            event.preventDefault()
            this.highlight((this.highlighted + (event.key === "ArrowDown" ? 1 : -1) + this.found.length) % this.found.length)
        } else if (event.key === "Enter") {
            event.preventDefault()
            this.chooseHighlighted()
        }
    }

    choose(event) { this.pick(this.found[Number(event.currentTarget.dataset.index)]) }

    async chooseHighlighted() {
        const typed = this.queryTarget.value.trim()
        if (typed.length < 2) return this.showErrors({ venue: "Enter the name of the venue." })
        // Enter pressed before the list came back.
        clearTimeout(this.waiting)
        if (this.typedFor !== typed || this.resultsTarget.classList.contains("hidden")) await this.find(typed)
        this.pick(this.found[this.highlighted])
    }

    pick(venue) {
        if (!venue) return
        if (!venue.newPlace) return this.settle({ venue })
        this.enterNew(this.queryTarget.value.trim())
    }

    enterNew(name) {
        this.placeTarget.querySelector("[data-field=name]").value = name
        this.go("new")
        // Its name is there already: the address is what's missing.
        if (window.matchMedia("(min-width: 640px)").matches) this.placeTarget.querySelector("[data-field=address1]").focus()
    }

    // ---- a new place ----

    get entered() {
        const place = {}
        this.placeTarget.querySelectorAll("[data-field]").forEach((field) => { place[field.dataset.field] = field.type === "checkbox" ? (field.checked ? "1" : "") : field.value.trim() })
        return place
    }

    async check(event) {
        const button = event.currentTarget
        button.disabled = true
        this.clearErrors()
        this.placeNow = this.entered
        const answer = await this.ask(this.checkUrlValue, this.form({ place: this.placeNow, for: this.forValue }))
        button.disabled = false
        if (!answer) return this.showErrors({ name: "Something went wrong. Please try again." })
        if (answer.errors) return this.showErrors(answer.errors)
        this.checked = answer
        if (!answer.corrected) return this.askAboutSame()
        const [corrected, entered] = this.correctedTarget.querySelectorAll("[data-choice-title]")
        corrected.textContent = answer.corrected.line
        entered.textContent = answer.entered
        this.correctedTarget.querySelector("input").checked = true
        this.go("corrected")
    }

    useAddress() {
        if (this.correctedTarget.querySelector("input:checked").value === "corrected") {
            const { address1, city, state, postal_code } = this.checked.corrected
            this.placeNow = { ...this.placeNow, address1, city, state, postal_code }
        } else {
            this.placeNow = this.entered
        }
        this.askAboutSame()
    }

    askAboutSame() {
        const venues = this.checked.venues
        if (!venues.length) return this.settle({ place: this.placeNow })
        this.sameWordsTarget.textContent = `You entered “${this.placeNow.name}”. We already have ${venues.length > 1 ? `${venues.length} venues` : "a venue"} at ${this.checked.street}.`
        const answers = venues.map((venue, index) => this.sameRow(index, `Yes, it’s ${venue.name}`, venue.address))
        answers.push(this.sameRow("different", "No, it’s a different venue", `${this.placeNow.name} will be added at the same address.`))
        this.sameTarget.replaceChildren(...answers)
        this.sameTarget.querySelector("input").checked = true
        this.go("same")
    }

    sameRow(value, title, line) {
        const row = this.sameTemplateTarget.content.firstElementChild.cloneNode(true)
        row.querySelector("input").value = value
        row.querySelector("[data-choice-title]").textContent = title
        row.querySelector("[data-choice-line]").textContent = line
        return row
    }

    settleSame() {
        const answer = this.sameTarget.querySelector("input:checked").value
        this.settle(answer === "different" ? { place: this.placeNow, different: true } : { venue: this.checked.venues[Number(answer)] })
    }

    // ---- the last step ----

    settle(choice) {
        // One of the organization's own already: there is nothing to add.
        if (choice.venue?.location_id) {
            this.close()
            return this.dispatch("saved", { detail: { id: choice.venue.location_id, name: choice.venue.name, path: `/manage/locations/${choice.venue.location_id}` } })
        }
        this.choice = choice
        this.showResults(false)
        this.showChosen()
        this.drawRooms(choice.venue?.rooms || [])
        this.clearErrors("venue")
        // A page that needs the venue alone: there is nothing more to ask.
        if (this.directValue) return this.send(this.current.querySelector("[data-main]"))
        this.at === "last" ? this.show("last") : this.go("last")
    }

    showChosen() {
        const chosen = this.choice
        this.chosenTarget.classList.toggle("hidden", !chosen)
        if (this.firstValue === "last") this.searchTarget.classList.toggle("hidden", !!chosen)
        this.withVenueTargets.forEach((one) => one.classList.toggle("hidden", !chosen))
        if (!chosen) return
        const place = chosen.place
        this.chosenNameTarget.textContent = chosen.venue?.name || place.name
        this.chosenAddressTarget.textContent = chosen.venue?.address || [place.address1, place.address2, place.city, `${place.state} ${place.postal_code}`].filter(Boolean).join(", ")
    }

    change() {
        this.choice = null
        this.showChosen()
        this.trail = []
        this.show(this.firstValue)
        this.queryTarget.focus()
        this.queryTarget.select()
    }

    // Which of the venue's rooms they use.
    drawRooms(names) {
        if (this.hasRoomsTarget) this.roomsTarget.replaceChildren()
        this.element.querySelectorAll("[data-more-room]").forEach((row) => row.remove())
        if (this.hasRoomsTarget) names.forEach((name) => {
            const row = this.roomTemplateTarget.content.firstElementChild.cloneNode(true)
            row.querySelector("input").value = name
            row.querySelector("span").textContent = name
            this.roomsTarget.append(row)
        })
        this.element.dispatchEvent(new CustomEvent("venue-finder:rooms", { detail: { names }, bubbles: true }))
    }

    save(event) { this.send(event.currentTarget) }

    // The answer to "Is it this one?" goes with everything they entered.
    sendAnswer(event) { this.send(event.currentTarget, this.askedTarget.querySelector("input:checked").value) }

    async send(button, same) {
        if (!this.choice) return this.showErrors({ venue: "Choose the venue." })
        button.disabled = true
        this.clearErrors()
        const data = new FormData()
        this.lastTarget.querySelectorAll("input[name], textarea[name], select[name]").forEach((field) => {
            if (!["checkbox", "radio"].includes(field.type) || field.checked) data.append(field.name, field.value)
        })
        if (this.choice.venue) data.append("venue_id", this.choice.venue.id)
        else this.form({ place: this.choice.place, different: this.choice.different ? "1" : "" }, data)
        if (same) data.append("same", same)
        const answer = await this.ask(this.saveUrl, data, this.method)
        button.disabled = false
        if (!answer) return this.showErrors({ base: "Something went wrong. Please try again." })
        if (answer.errors) { this.show("last"); return this.showErrors(answer.errors) }
        if (answer.asks) return this.askWhich(answer)
        this.close()
        this.dispatch("saved", { detail: answer })
    }

    // A show like theirs is here already: is it the same one?
    askWhich({ asks, words }) {
        this.askedWordsTarget.textContent = words
        const rows = asks.map(({ value, line }) => this.sameRow(value, "Yes, I’m in this one", line))
        rows.push(this.sameRow("different", "No, it’s a different show", "Yours will be added as a show of its own."))
        this.askedTarget.replaceChildren(...rows)
        this.askedTarget.querySelector("input").checked = true
        this.go("asked")
    }

    // ---- shared ----

    // JSON back, or nothing when the request failed.
    async ask(url, body, method = "POST") {
        try {
            const response = await fetch(url, {
                method: body ? method : "GET", body, credentials: "same-origin",
                headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
            })
            return response.ok || response.status === 422 ? await response.json() : null
        } catch {
            return null
        }
    }

    form(values, data = new FormData()) {
        Object.entries(values).forEach(([name, value]) => {
            if (value && typeof value === "object") Object.entries(value).forEach(([inner, one]) => data.append(`${name}[${inner}]`, one ?? ""))
            else data.append(name, value ?? "")
        })
        return data
    }

    showErrors(errors) {
        let first
        Object.entries(errors).forEach(([field, words]) => {
            const line = this.current.querySelector(`[data-venue-finder-target~="error"][data-for="${field}"]`) || this.current.querySelector('[data-venue-finder-target~="error"][data-for="base"]')
            if (!line) return
            line.textContent = [words].flat()[0]
            line.classList.remove("hidden")
            const input = this.current.querySelector(`[data-field="${field}"]`)
            input?.classList.add("!border-red-600")
            first ||= input || line
        })
        first?.focus?.()
        first?.scrollIntoView?.({ block: "nearest" })
    }

    clearErrors(only) {
        this.errorTargets.forEach((line) => { if (!only || line.dataset.for === only) { line.textContent = ""; line.classList.add("hidden") } })
        this.element.querySelectorAll("[data-field]").forEach((field) => { if (!only || field.dataset.field === only) field.classList.remove("!border-red-600") })
    }
}
