import { Controller } from "@hotwired/stimulus"

// The send window's "When": now, or at a set time. Picking a time opens the
// date field, shows what scheduling means, and the Send button (in the
// window's footer, outside this element) says Schedule.
export default class extends Controller {
    static targets = ["now", "later", "at", "words"]

    connect() {
        this.button = document.querySelector("[data-send-button]")
        this.label = this.button ? this.button.textContent.trim() : ""
    }

    later() {
        this.laterTarget.checked = true
        this.pick()
    }

    pick() {
        const later = this.laterTarget.checked
        this.atTarget.disabled = !later
        this.wordsTarget.classList.toggle("hidden", !later)
        if (!this.button) return
        const words = later ? this.label.replace(/^Send\b/, "Schedule").replace(/ and send$/, " and schedule") : this.label
        this.setLabel(words)
    }

    // The button's words sit in its last text node (an icon may come first).
    setLabel(words) {
        const nodes = Array.from(this.button.childNodes).filter(node => node.nodeType === Node.TEXT_NODE && node.textContent.trim())
        if (nodes.length) nodes[nodes.length - 1].textContent = words
        else this.button.textContent = words
    }
}
