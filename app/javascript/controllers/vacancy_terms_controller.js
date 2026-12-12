import { Controller } from "@hotwired/stimulus"

// The vacancy page for several acts one person gave up (Tim, 2026-12-12).
// Choosing between different people taking different acts and one person
// taking all of them swaps the invitation's subject and words for that
// choice's own, until the manager changes either: their own words stay.
export default class extends Controller {
    static targets = ["subject", "body"]
    static values = { drafts: Object }

    connect() {
        this.edited = false
    }

    edit() {
        this.edited = true
    }

    choose(event) {
        if (this.edited) return

        const draft = this.draftsValue[event.target.value === "1" ? "together" : "separately"]
        if (!draft) return

        if (this.hasSubjectTarget) this.subjectTarget.value = draft.subject
        if (this.hasBodyTarget && this.bodyTarget.editor) this.bodyTarget.editor.loadHTML(draft.body)
    }
}
