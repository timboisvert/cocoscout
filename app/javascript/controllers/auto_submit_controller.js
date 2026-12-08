import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static values = {
        debounce: { type: Number, default: 0 }
    }

    connect() {
        this.timeout = null
        this.submitting = false
    }

    submit() {
        // Prevent double submissions
        if (this.submitting) return

        if (this.debounceValue > 0) {
            clearTimeout(this.timeout)
            this.timeout = setTimeout(() => {
                this.performSubmit()
            }, this.debounceValue)
        } else {
            this.performSubmit()
        }
    }

    // Submit only when the click landed on this element itself (a sheet's
    // backdrop), never on something inside it. The sheet's own
    // stopPropagation can't be relied on for this: Stimulus skips an
    // ancestor's action when the click's target is itself a nested controller
    // of the same name, which every "open a modal" button inside a sheet is.
    // Those clicks used to reach a plain submit here, save the page, and the
    // redraw closed the modal that had just opened (Tim, 2026-11-27).
    submitOnBackdrop(event) {
        if (event.target === event.currentTarget) this.submit()
    }

    performSubmit() {
        if (this.submitting) return
        this.submitting = true

        this.element.requestSubmit()

        // Reset after a short delay to allow for turbo stream response
        setTimeout(() => {
            this.submitting = false
        }, 500)
    }
}
