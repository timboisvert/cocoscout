import { Controller } from "@hotwired/stimulus"

// Finding a patron by name or email, in a patron's windows (Ticketing →
// Patrons). With a visit address, choosing one opens it (the merge window:
// the page with both records side by side). Without, the chosen patron
// joins the list in the form (the household window), and Take out marks
// someone to leave it. Nothing is saved until the form is.
export default class extends Controller {
    static targets = ["query", "results", "members"]
    static values = { url: String, visit: String }

    find() {
        clearTimeout(this.waiting)
        const typed = this.queryTarget.value.trim()
        if (typed.length < 2) return this.resultsTarget.replaceChildren()
        this.waiting = setTimeout(() => this.ask(typed), 180)
    }

    async ask(typed) {
        const url = new URL(this.urlValue, location.origin)
        url.searchParams.set("q", typed)
        const response = await fetch(url, { headers: { Accept: "application/json" } })
        if (!response.ok || this.queryTarget.value.trim() !== typed) return
        const { patrons } = await response.json()
        const chosen = this.hasMembersTarget ? [...this.membersTarget.querySelectorAll("[data-member]")].map((row) => row.dataset.member) : []
        const found = patrons.filter((patron) => !chosen.includes(String(patron.id)))
        this.resultsTarget.replaceChildren(...(found.length ? found.map((patron) => this.row(patron)) : [this.none()]))
    }

    row(patron) {
        const row = document.createElement("button")
        row.type = "button"
        row.className = "w-full px-4 py-2.5 text-left hover:bg-pink-50 cursor-pointer"
        row.append(this.words("block text-sm font-medium text-gray-900", patron.name), this.words("block text-xs text-gray-600 truncate", patron.email || ""))
        row.addEventListener("click", () => this.choose(patron))
        return row
    }

    words(className, textContent) { return Object.assign(document.createElement("span"), { className, textContent }) }

    none() { return Object.assign(document.createElement("p"), { className: "px-4 py-3 text-sm text-gray-600", textContent: "No patron found." }) }

    choose(patron) {
        if (this.visitValue) return window.Turbo.visit(this.visitValue.replace("PATRON", patron.id))

        const row = document.createElement("li")
        row.className = "flex items-center gap-3 px-4 py-2.5"
        row.dataset.member = patron.id
        const avatar = this.words("w-10 h-10 flex-none rounded-lg bg-gray-200 flex items-center justify-center text-gray-600 font-bold text-sm", patron.initials)
        const who = this.words("min-w-0 flex-1", "")
        who.append(this.words("block text-sm font-medium text-gray-900", patron.name), this.words("block text-xs text-gray-600 truncate", patron.email || ""))
        const input = Object.assign(document.createElement("input"), { type: "hidden", name: "add_ids[]", value: patron.id })
        row.append(avatar, who, input)
        this.membersTarget.append(row)
        this.queryTarget.value = ""
        this.resultsTarget.replaceChildren()
    }

    takeOut(event) {
        const row = event.currentTarget.closest("[data-member]")
        const input = Object.assign(document.createElement("input"), { type: "hidden", name: "remove_ids[]", value: event.currentTarget.dataset.memberId })
        this.element.append(input)
        row.remove()
    }
}
