import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// Headshots, in My profile (shared/profiles/_headshots). Every form is the
// photo's own, drawn by the server; this only chooses a file, sends the
// forms, and asks before a photo is removed. A save redraws the section.
const KINDS = ["image/jpeg", "image/jpg", "image/png"]

export default class extends Controller {
    static targets = ["form", "file", "add", "addWords", "error"]

    // The last tile: choose a photo.
    choose() {
        this.say("")
        this.fileTarget.click()
    }

    // A photo was chosen: it is saved at once.
    chosen() {
        const file = this.fileTarget.files[0]
        if (!file) return
        if (!KINDS.includes(file.type)) {
            this.fileTarget.value = ""
            return this.say("A headshot is a JPG or PNG photo. Choose another file.")
        }
        this.addTarget.disabled = true
        this.addWordsTarget.textContent = "Adding…"
        this.formTarget.requestSubmit()
    }

    // The save answered. One that worked redrew the section; one that did not leaves the tile as it was.
    sent() {
        if (!this.hasAddTarget) return
        this.addTarget.disabled = false
        this.addWordsTarget.textContent = "Add a headshot"
        this.fileTarget.value = ""
    }

    // A menu item that only sends its photo's form (make this the main headshot).
    send(event) {
        document.getElementById(event.currentTarget.dataset.formId)?.requestSubmit()
    }

    // Remove headshot: asks first. The button is read before the question, which outlasts the click.
    async remove(event) {
        const { formId, main, others } = event.currentTarget.dataset
        const message = main === "true" && Number(others) > 0
            ? "It comes off your profile, and your next photo becomes the main headshot."
            : "It comes off your profile."
        if (!(await confirmDialog({ title: "Remove this headshot?", message, confirmText: "Remove" }))) return
        document.getElementById(formId)?.requestSubmit()
    }

    say(words) {
        if (!this.hasErrorTarget) return
        this.errorTarget.textContent = words
        this.errorTarget.hidden = !words
    }
}
