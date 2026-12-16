import { Controller } from "@hotwired/stimulus"

// A producer's organization in the first setup: the time zone their browser
// keeps, until their show has a venue; and one name for the show and the
// organization, for someone with one show.
export default class extends Controller {
    static targets = ["zone", "same", "label", "hint", "button"]

    connect() {
        if (this.hasZoneTarget) this.zoneTarget.value = Intl.DateTimeFormat().resolvedOptions().timeZone || ""
    }

    sameName() {
        this.sameTarget.value = this.sameTarget.value ? "" : "1"
        this.swap(this.labelTarget, this.labelTarget)
        this.swap(this.hintTarget, this.hintTarget)
        const button = this.buttonTarget
        this.swap(button, [...button.childNodes].find((node) => node.nodeType === Node.TEXT_NODE && node.textContent.trim()) || button.querySelector("span") || button)
        document.getElementById("name").focus()
    }

    // Each carries its other words.
    swap(element, words) {
        const was = words.textContent.trim()
        words.textContent = element.dataset.other
        element.dataset.other = was
    }
}
