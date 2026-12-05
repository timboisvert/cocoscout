import { Controller } from "@hotwired/stimulus"

// The pink phrase in an audience page's headline opens a list of every
// audience page (Tim, 2026-12-04). Escape or a click anywhere else closes it.
export default class extends Controller {
    static targets = ["button", "menu", "chevron"]

    connect() {
        this.onKey = (event) => { if (event.key === "Escape" && this.isOpen) { this.close(); this.buttonTarget.focus() } }
        this.onClick = (event) => { if (this.isOpen && !this.element.contains(event.target)) this.close() }
        document.addEventListener("keydown", this.onKey)
        document.addEventListener("click", this.onClick)
    }

    disconnect() {
        document.removeEventListener("keydown", this.onKey)
        document.removeEventListener("click", this.onClick)
    }

    get isOpen() { return !this.menuTarget.hidden }

    toggle() { this.isOpen ? this.close() : this.open() }

    open() {
        this.menuTarget.hidden = false
        this.buttonTarget.setAttribute("aria-expanded", "true")
        if (this.hasChevronTarget) this.chevronTarget.classList.add("rotate-180")
    }

    close() {
        this.menuTarget.hidden = true
        this.buttonTarget.setAttribute("aria-expanded", "false")
        if (this.hasChevronTarget) this.chevronTarget.classList.remove("rotate-180")
    }
}
