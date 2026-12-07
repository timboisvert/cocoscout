import { Controller } from "@hotwired/stimulus"

// Step 3 of writing an email, "When" and the button that sends it. Now
// leaves the button reading what it sends; Later opens the day and the
// time, the button reads "Schedule it", and the line under it says when the
// email goes, in the words of the day and time chosen. A time that has
// already passed is said so, and the button waits for a later one.
export default class extends Controller {
    static targets = ["now", "later", "day", "time", "laterWords", "button", "line"]
    static values = { nowLabel: String, laterExtra: String, soonest: String }

    connect() {
        this.nowLine = this.hasLineTarget ? this.lineTarget.textContent : ""
        this.pick()
    }

    pick() {
        const later = this.hasLaterTarget && this.laterTarget.checked
        if (this.hasDayTarget) this.dayTarget.disabled = !later
        if (this.hasTimeTarget) this.timeTarget.disabled = !later
        if (this.hasLaterWordsTarget) this.laterWordsTarget.classList.toggle("hidden", !later)
        if (!this.hasButtonTarget) return
        const passed = later && `${this.dayTarget.value}T${this.timeTarget.value}` < this.soonestValue
        this.setLabel(later ? "Schedule it" : this.nowLabelValue)
        this.buttonTarget.disabled = passed
        this.buttonTarget.classList.toggle("opacity-50", passed)
        if (!this.hasLineTarget) return
        if (!later) this.lineTarget.textContent = this.nowLine
        else if (passed) this.lineTarget.textContent = "That time has already passed. Choose a later one."
        else this.lineTarget.textContent = `It goes on ${this.words(this.dayTarget)} at ${this.words(this.timeTarget)}. You can unschedule it any time before then.${this.laterExtraValue}`
    }

    // Pressed once: the button can't send it twice.
    sending() {
        if (!this.hasButtonTarget) return
        this.buttonTarget.disabled = true
        this.buttonTarget.classList.add("opacity-50")
    }

    words(select) {
        const option = select.selectedOptions[0]
        return option ? option.textContent.trim() : ""
    }

    // The button's words sit in its last text node (an icon may come first).
    setLabel(words) {
        const nodes = Array.from(this.buttonTarget.querySelectorAll("*")).concat([this.buttonTarget])
            .flatMap(element => Array.from(element.childNodes)).filter(node => node.nodeType === Node.TEXT_NODE && node.textContent.trim())
        if (nodes.length) nodes[nodes.length - 1].textContent = words
        else this.buttonTarget.textContent = words
    }
}
