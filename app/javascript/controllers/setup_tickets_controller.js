import { Controller } from "@hotwired/stimulus"

// The first show's ticket types: adding and removing rows, and what a buyer
// really pays for the price entered (the server's own arithmetic).
export default class extends Controller {
    static targets = ["rows", "row", "template", "fees", "words"]
    static values = { url: String }

    connect() { this.update() }
    disconnect() { clearTimeout(this.waiting) }

    add() {
        this.rowsTarget.insertAdjacentHTML("beforeend", this.templateTarget.innerHTML.replaceAll("NEW", Date.now()))
        this.rowTargets.at(-1).querySelector("input").focus()
    }

    remove(event) {
        event.currentTarget.closest("[data-setup-tickets-target=row]").remove()
        this.update()
    }

    update() {
        clearTimeout(this.waiting)
        this.waiting = setTimeout(() => this.work(), 200)
    }

    async work() {
        const rows = this.rowTargets.map((row) => ({ name: row.querySelector("[data-field=name]").value.trim(), price: row.querySelector("[data-field=price]").value.trim() }))
                                    .filter(({ price }) => price && !Number.isNaN(Number(price.replace(/[$,\s]/g, ""))))
        const asked = this.asked = {}
        const lines = await Promise.all(rows.map((row) => this.line(row, rows.length > 1)))
        if (asked !== this.asked) return
        this.wordsTarget.replaceChildren(...lines.filter(Boolean).flatMap((line, index) => index ? [document.createElement("br"), ...line] : line))
        this.wordsTarget.classList.toggle("hidden", !lines.some(Boolean))
    }

    async line({ name, price }, several) {
        const fees = this.feesTarget.value
        let answer
        try {
            const response = await fetch(`${this.urlValue}?${new URLSearchParams({ price, fee_mode: fees })}`, { headers: { Accept: "application/json" } })
            if (!response.ok) return null
            answer = await response.json()
        } catch {
            return null
        }
        const what = several && name ? ` for ${name}` : ""
        if (answer.free) return [`A buyer pays nothing${what}, and there are no fees.`]
        const bold = (words) => Object.assign(document.createElement("b"), { className: "font-semibold text-gray-900", textContent: words })
        return ["A buyer pays ", bold(answer.pays), `${what}${fees === "buyer" ? ", with every fee included" : ""}, and you receive `, bold(answer.receives), "."]
    }
}
