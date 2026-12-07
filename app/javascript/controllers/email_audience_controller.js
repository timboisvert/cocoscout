import { Controller } from "@hotwired/stimulus"

// Step 2 of writing an email, Send to: the segments and lists it goes to,
// single people added by name, and what is left out. Every choice saves as
// it is made, and the server answers with the chosen labels and the sum on
// the right drawn again, by the same code that picks the real recipients.
// What is chosen lives in the form itself (tick boxes, and hidden fields
// inside the labels), so the page is always what was saved.
export default class extends Controller {
    static targets = ["form", "status", "toChips", "peopleChips", "outChips", "summary", "rows", "noRows",
        "peopleInput", "peopleResults", "outInput", "outPanel", "outPeople", "outNone", "whyInput", "whyAnswer"]
    static values = { peopleUrl: String, whyUrl: String }

    connect() {
        this.saving = false
        this.again = false
        this.failed = false
        this.waiting = null
        this.onAway = event => this.away(event)
        this.onLeave = event => this.beforeVisit(event)
        document.addEventListener("click", this.onAway)
        document.addEventListener("click", this.onLeave, true)
    }

    disconnect() {
        document.removeEventListener("click", this.onAway)
        document.removeEventListener("click", this.onLeave, true)
        clearTimeout(this.waiting)
        clearTimeout(this.retry)
    }

    // --- saving ---

    changed(event) {
        if (event.target.matches("input[type=checkbox]")) this.save()
    }

    submit(event) {
        event.preventDefault()
        this.save()
    }

    save() {
        clearTimeout(this.retry)
        if (this.saving) { this.again = true; return this.running }
        this.saving = true
        this.dirty = false
        this.say()
        this.running = (async () => {
            try {
                const response = await fetch(this.formTarget.action, {
                    method: "PATCH",
                    headers: { "Accept": "application/json", "X-CSRF-Token": this.token() },
                    body: new FormData(this.formTarget),
                    credentials: "same-origin"
                })
                const answer = await response.json().catch(() => ({}))
                if (response.status === 409) { this.locked = answer.error || "This email can't be changed now." }
                if (!response.ok || !answer.saved) throw new Error("not saved")
                this.failed = false
                // A newer choice is already on its way: its answer is the one to draw.
                if (!this.again) this.draw(answer)
            } catch (_error) {
                this.failed = true
                if (!this.locked) this.retry = setTimeout(() => this.save(), 5000)
            } finally {
                this.saving = false
            }
            if (this.again) { this.again = false; await this.save() }
            this.say()
        })()
        return this.running
    }

    draw(answer) {
        if (answer.chips) {
            this.toChipsTarget.innerHTML = answer.chips.to
            this.peopleChipsTarget.innerHTML = answer.chips.people.trim()
            this.outChipsTarget.innerHTML = answer.chips.out.trim()
        }
        if (typeof answer.summary === "string") this.summaryTarget.innerHTML = answer.summary
        if (this.hasWhyInputTarget && this.whyInputTarget.value.trim().length >= 2) this.askWhy()
    }

    say() {
        if (!this.hasStatusTarget) return
        const trouble = !!this.locked || this.failed
        this.statusTarget.textContent = this.locked || (this.failed ? "Not saved. Trying again." : (this.saving ? "Saving…" : "Saved"))
        this.statusTarget.classList.toggle("text-amber-700", trouble)
        this.statusTarget.classList.toggle("font-medium", trouble)
        this.statusTarget.classList.toggle("text-gray-500", !trouble)
    }

    // A link away (Back, Next) waits for the save that is under way.
    beforeVisit(event) {
        const link = event.target.closest?.("a[href]")
        if (!link || this.leaving || !this.saving) return
        if (event.metaKey || event.ctrlKey || event.shiftKey || link.target === "_blank" || link.getAttribute("href").startsWith("#")) return
        event.preventDefault()
        event.stopImmediatePropagation()
        this.running.then(() => { this.leaving = true; link.click(); this.leaving = false })
    }

    token() {
        return document.querySelector('meta[name="csrf-token"]')?.content || ""
    }

    // --- sent to ---

    // The X on a chosen segment or list unticks its box.
    untick(event) {
        const box = document.getElementById(event.currentTarget.dataset.box)
        if (box) box.checked = false
        event.currentTarget.closest("[data-chip]")?.remove()
        this.save()
    }

    // The X on a person, or on something left out: its label holds its field.
    drop(event) {
        event.currentTarget.closest("[data-chip]")?.remove()
        this.save()
    }

    filter(event) {
        const words = event.currentTarget.value.trim().toLowerCase()
        let shown = 0
        this.rowsTarget.querySelectorAll("[data-group]").forEach(group => {
            let any = false
            group.querySelectorAll("[data-row]").forEach(row => {
                const fits = !words || row.dataset.words.includes(words)
                row.classList.toggle("hidden", !fits)
                if (fits) { any = true; shown += 1 }
            })
            group.classList.toggle("hidden", !any)
        })
        this.noRowsTarget.classList.toggle("hidden", shown > 0)
    }

    // --- single people ---

    findPeople() {
        const words = this.peopleInputTarget.value.trim()
        clearTimeout(this.waiting)
        if (words.length < 2) { this.peopleResultsTarget.classList.add("hidden"); return }
        this.waiting = setTimeout(async () => {
            const people = await this.people(words)
            const taken = new Set(Array.from(this.peopleChipsTarget.querySelectorAll("input[name='follower_ids[]']")).map(input => input.value))
            this.list(this.peopleResultsTarget, people.filter(person => !taken.has(String(person.id))), "addPerson", "No follower matches those words.")
            this.peopleResultsTarget.classList.remove("hidden")
        }, 200)
    }

    addPerson(event) {
        this.hold(this.peopleChipsTarget, "follower_ids[]", event.currentTarget.dataset.id, event.currentTarget.dataset.name)
        this.peopleInputTarget.value = ""
        this.peopleResultsTarget.classList.add("hidden")
        this.save()
    }

    // --- left out ---

    findOut() {
        const words = this.outInputTarget.value.trim().toLowerCase()
        let shown = 0
        this.outPanelTarget.querySelectorAll("[data-out-option]").forEach(option => {
            const taken = this.outChipsTarget.querySelector(`input[name="${option.dataset.field}"][value="${option.dataset.value}"]`)
            const fits = !taken && (!words || option.dataset.words.includes(words))
            option.classList.toggle("hidden", !fits)
            if (fits) shown += 1
        })
        this.outPanelTarget.classList.remove("hidden")
        clearTimeout(this.waiting)
        if (words.length < 2) {
            this.outPeopleTarget.innerHTML = ""
            this.outNoneTarget.classList.toggle("hidden", shown > 0)
            return
        }
        this.waiting = setTimeout(async () => {
            const people = await this.people(words)
            const taken = new Set(Array.from(this.outChipsTarget.querySelectorAll("input[name='exclude_follower_ids[]']")).map(input => input.value))
            const fresh = people.filter(person => !taken.has(String(person.id)))
            this.list(this.outPeopleTarget, fresh, "leaveOutPerson", "")
            this.outNoneTarget.classList.toggle("hidden", shown + fresh.length > 0)
        }, 200)
    }

    leaveOut(event) {
        const { field, value, single } = event.currentTarget.dataset
        // One of a kind (the last so-many days): a new choice takes the old one's place.
        if (single === "true") this.outChipsTarget.querySelectorAll(`input[name="${field}"]`).forEach(input => input.closest("[data-chip]").remove())
        this.hold(this.outChipsTarget, field, value, event.currentTarget.textContent.trim())
        this.closeOut()
        this.save()
    }

    leaveOutPerson(event) {
        this.hold(this.outChipsTarget, "exclude_follower_ids[]", event.currentTarget.dataset.id, event.currentTarget.dataset.name)
        this.closeOut()
        this.save()
    }

    closeOut() {
        this.outInputTarget.value = ""
        this.outPeopleTarget.innerHTML = ""
        this.outPanelTarget.classList.add("hidden")
    }

    // --- shared ---

    async people(words) {
        try {
            const url = new URL(this.peopleUrlValue, window.location.origin)
            url.searchParams.set("q", words)
            const response = await fetch(url, { headers: { "Accept": "application/json" }, credentials: "same-origin" })
            const answer = await response.json()
            return answer.people || []
        } catch (_error) {
            return []
        }
    }

    // Followers found, as rows to click.
    list(holder, people, action, none) {
        holder.innerHTML = ""
        people.forEach(person => {
            const row = document.createElement("button")
            row.type = "button"
            row.className = "flex w-full items-baseline gap-2 px-4 py-2 text-left text-sm hover:bg-pink-50 cursor-pointer"
            row.dataset.action = `click->email-audience#${action}`
            row.dataset.id = person.id
            row.dataset.name = person.name
            const name = document.createElement("span")
            name.className = "text-gray-900"
            name.textContent = person.name
            row.appendChild(name)
            const more = [person.email, person.note].filter(Boolean).join(" · ")
            if (more) {
                const line = document.createElement("span")
                line.className = "text-xs text-gray-500 truncate"
                line.textContent = more
                row.appendChild(line)
            }
            holder.appendChild(row)
        })
        if (people.length === 0 && none) {
            const empty = document.createElement("p")
            empty.className = "px-4 py-2 text-sm text-gray-500"
            empty.textContent = none
            holder.appendChild(empty)
        }
    }

    // A label holding its own field, until the save draws the real one.
    hold(holder, field, value, words) {
        if (holder.querySelector(`input[name="${field}"][value="${value}"]`)) return
        const chip = document.createElement("span")
        chip.dataset.chip = "new"
        chip.className = "inline-flex items-center rounded-full border border-pink-200 bg-pink-50 px-3 py-1 text-sm text-pink-900"
        const input = document.createElement("input")
        input.type = "hidden"
        input.name = field
        input.value = value
        chip.append(input, document.createTextNode(words))
        holder.appendChild(chip)
    }

    away(event) {
        if (!event.target.closest?.("[data-finder]")) {
            if (this.hasPeopleResultsTarget) this.peopleResultsTarget.classList.add("hidden")
            if (this.hasOutPanelTarget) this.outPanelTarget.classList.add("hidden")
        }
    }

    // --- is someone getting it? ---

    why() {
        clearTimeout(this.whyWaiting)
        if (this.whyInputTarget.value.trim().length < 2) { this.whyAnswerTarget.innerHTML = ""; return }
        this.whyWaiting = setTimeout(() => this.askWhy(), 250)
    }

    async askWhy() {
        const words = this.whyInputTarget.value.trim()
        let people = []
        try {
            const url = new URL(this.whyUrlValue, window.location.origin)
            url.searchParams.set("q", words)
            const response = await fetch(url, { headers: { "Accept": "application/json" }, credentials: "same-origin" })
            people = (await response.json()).people || []
        } catch (_error) {
            people = []
        }
        if (words !== this.whyInputTarget.value.trim()) return
        const holder = this.whyAnswerTarget
        holder.innerHTML = ""
        people.forEach(person => {
            const line = document.createElement("p")
            line.className = `rounded-lg px-3 py-2 text-sm ${person.gets ? "bg-green-50 text-green-900" : "bg-gray-100 text-gray-800"}`
            line.dataset.gets = String(person.gets)
            line.textContent = person.line
            holder.appendChild(line)
        })
        if (people.length === 0) {
            const none = document.createElement("p")
            none.className = "text-sm text-gray-500"
            none.textContent = "No follower matches those words."
            holder.appendChild(none)
        }
    }
}
