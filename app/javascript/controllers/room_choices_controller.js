import { Controller } from "@hotwired/stimulus"

// The rooms step of adding a location: the venue's rooms to tick, and more to
// name ("Add another room").
export default class extends Controller {
    static targets = ["words", "none", "more", "another"]

    // The venue was chosen: its own rooms are drawn by the finder.
    show(event) {
        if (!event.target.contains?.(this.element)) return
        const some = event.detail.names.length > 0
        this.wordsTarget.textContent = some ? "Which rooms will you use?" : "Rooms (optional)"
        this.noneTarget.classList.toggle("hidden", some)
    }

    clear(event) { if (event.target.contains?.(this.element)) this.moreTarget.replaceChildren() }

    add() {
        this.moreTarget.append(this.anotherTarget.content.cloneNode(true))
        this.moreTarget.lastElementChild.querySelector("input").focus()
    }

    remove(event) { event.currentTarget.closest("[data-more-room]").remove() }
}
