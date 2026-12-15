import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// Résumés, in My profile (shared/profiles/_resumes). Every form is drawn by
// the server; this opens the two windows, says what is missing before a
// form is sent, and asks before a file is removed. A save redraws the
// section, which closes whichever window sent it.
const KINDS = ["application/pdf", "image/jpeg", "image/jpg", "image/png"]
const WINDOWS = ["resume-add", "resume-rename"]

export default class extends Controller {
    static targets = ["file", "name", "addError", "renameId", "renameName", "renameError"]

    connect() {
        this.keyHandler = event => { if (event.key === "Escape") this.close() }
    }

    disconnect() {
        document.removeEventListener("keydown", this.keyHandler)
    }

    openAdd(event) {
        this.fileTarget.form.reset()
        this.say(this.addErrorTarget, "")
        this.open(event, "resume-add", this.fileTarget)
    }

    // A file was chosen: one a résumé cannot be is refused here, and the name is offered from the file's own.
    fileChosen() {
        const file = this.fileTarget.files[0]
        if (!file) return
        if (!KINDS.includes(file.type)) {
            this.fileTarget.value = ""
            return this.say(this.addErrorTarget, "A résumé is a PDF, JPG, or PNG file. Choose another file.")
        }
        this.say(this.addErrorTarget, "")
        if (!this.nameTarget.value.trim()) this.nameTarget.value = file.name.replace(/\.[^.]+$/, "").replace(/[_-]+/g, " ").slice(0, 100)
    }

    // Add résumé: nothing is sent without a file and a name.
    checkAdd(event) {
        let missing = null
        if (!this.fileTarget.files[0]) missing = [ this.fileTarget, "Choose a file." ]
        else if (!this.nameTarget.value.trim()) missing = [ this.nameTarget, "Enter a name." ]
        this.say(this.addErrorTarget, missing ? missing[1] : "")
        if (!missing) return
        event.preventDefault()
        missing[0].focus()
    }

    // A file's menu, Rename: the window opens holding that file's name.
    openRename(event) {
        const { resumeId, resumeName } = event.currentTarget.dataset
        this.renameIdTarget.value = resumeId
        this.renameNameTarget.value = resumeName
        this.renameErrorTarget.hidden = true
        this.open(event, "resume-rename", this.renameNameTarget)
    }

    checkRename(event) {
        const missing = !this.renameNameTarget.value.trim()
        this.renameErrorTarget.hidden = !missing
        if (!missing) return
        event.preventDefault()
        this.renameNameTarget.focus()
    }

    // A save that did not work leaves its window open; the notice says why.
    sent(event) {
        if (event.detail?.success) document.removeEventListener("keydown", this.keyHandler)
    }

    // A menu item that only sends its file's form (move to the top).
    send(event) {
        document.getElementById(event.currentTarget.dataset.formId)?.requestSubmit()
    }

    // Remove résumé: asks first. The button is read before the question, which outlasts the click.
    async remove(event) {
        const { formId, resumeName } = event.currentTarget.dataset
        if (!(await confirmDialog({ title: "Remove this résumé?", message: `${resumeName || "This file"} comes off your profile.`, confirmText: "Remove" }))) return
        document.getElementById(formId)?.requestSubmit()
    }

    close(event) {
        if (event) event.preventDefault()
        WINDOWS.forEach(id => document.getElementById(id)?.classList.add("hidden"))
        document.removeEventListener("keydown", this.keyHandler)
        const opener = this.opener
        this.opener = null
        if (opener?.isConnected) opener.focus({ preventScroll: true })
    }

    // ---- how the above is done

    open(event, id, first) {
        event.preventDefault()
        const pressed = event.currentTarget
        // Pressed in a row's menu: the keyboard goes back to that menu's button when the window closes.
        this.opener = pressed.closest("[data-row-actions]")?.querySelector("button[aria-haspopup]") || (pressed.offsetParent ? pressed : null)
        // A menu's own sheet, on a phone, has done its job.
        pressed.closest("[data-sheet]")?.classList.add("hidden")
        document.getElementById(id)?.classList.remove("hidden")
        document.addEventListener("keydown", this.keyHandler)
        setTimeout(() => {
            first.focus()
            if (first.type === "text") first.select()
        }, 50)
    }

    say(place, words) {
        place.textContent = words
        place.hidden = !words
    }
}
