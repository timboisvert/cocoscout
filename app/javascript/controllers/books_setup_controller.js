import { Controller } from "@hotwired/stimulus"

// Set up Books: the answers decide which built-in categories Books starts
// with. Each answer carries the flags it stands for (data-flags); each
// category the flags it is for (data-for, empty = everyone). Changing an
// answer re-ticks the categories nobody has touched by hand, and the count
// in the sentence beside the button follows; a category ticked or unticked
// by hand stays that way. "Review the categories" opens the lists, which
// are otherwise chosen by the answers alone. "Another" adds a row for a
// category of the organization's own.
export default class extends Controller {
    static targets = ["answer", "category", "badge", "customRows", "count", "categories", "reviewed", "reviewLink"]
    static values = { fixed: { type: Number, default: 0 } }

    connect() {
        // A box that already differs from its recommendation was chosen on purpose.
        this.categoryTargets.forEach(box => {
            if (box.checked !== (box.dataset.recommended === "true")) box.dataset.touched = "1"
        })
        this.recount()
    }

    flags() {
        const flags = new Set()
        this.answerTargets.forEach(input => {
            if (!input.checked) return
            (input.dataset.flags || "").split(" ").filter(Boolean).forEach(f => flags.add(f))
        })
        return flags
    }

    recommend() {
        const flags = this.flags()
        this.categoryTargets.forEach(box => {
            const wanted = (box.dataset.for || "").split(" ").filter(Boolean)
            const recommended = wanted.length === 0 || wanted.some(f => flags.has(f))
            box.dataset.recommended = recommended ? "true" : "false"
            if (!box.dataset.touched) box.checked = recommended
            const badge = this.badgeTargets.find(b => b.dataset.for === box.value)
            if (badge) badge.classList.toggle("hidden", !recommended)
        })
        this.recount()
    }

    touch(event) {
        event.target.dataset.touched = "1"
        this.recount()
    }

    // How many categories Books would start with: the ones everyone gets,
    // the organization's own, and every one ticked.
    recount() {
        if (!this.hasCountTarget) return
        this.countTarget.textContent = this.fixedValue + this.categoryTargets.filter(box => box.checked).length
    }

    // The lists are sent as chosen only once someone has opened them.
    review() {
        const hidden = this.categoriesTarget.classList.toggle("hidden")
        this.reviewLinkTarget.setAttribute("aria-expanded", hidden ? "false" : "true")
        if (!hidden) {
            this.reviewedTarget.value = "1"
            this.categoriesTarget.scrollIntoView({ behavior: "smooth", block: "start" })
        }
    }

    another(event) {
        const rows = event.target.closest("[data-books-setup-target='custom']").querySelector("[data-books-setup-target='customRows']")
        const row = rows.lastElementChild.cloneNode(true)
        row.querySelectorAll("input").forEach(input => { input.value = "" })
        rows.appendChild(row)
        row.querySelector("input").focus()
    }
}
