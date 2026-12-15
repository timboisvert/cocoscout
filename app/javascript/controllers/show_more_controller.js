import { Controller } from "@hotwired/stimulus"

// The start of something long, and a button that shows the rest of it in
// place: a bio, a list of credits, the dates after the first three
// (shared/_show_more is the button). Pressing it is one way: the rest stays.
//
//   start  what is shown until then and replaced by the rest (a bio's start); leave it out when the rest follows on
//   rest   what the button shows
//   button the button, which goes once it is pressed
export default class extends Controller {
    static targets = ["start", "rest", "button"]

    open() {
        this.startTargets.forEach((element) => { element.hidden = true })
        this.restTargets.forEach((element) => { element.hidden = false })
        this.buttonTargets.forEach((element) => { element.hidden = true })
        // The button that had the keyboard is gone: what it showed has it now.
        const shown = this.restTargets[0]
        if (!shown) return
        shown.tabIndex = -1
        shown.focus({ preventScroll: true })
    }
}
