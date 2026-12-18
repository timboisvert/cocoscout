import { Controller } from "@hotwired/stimulus"

// A résumé on a public profile opens in a window over the profile, to be
// read where the visitor is (Tim, 2026-12-18: "a view resume thing and it
// expands"). The link itself opens the résumé in a new tab, and that is what
// happens with no script, and for a PDF on a phone: a phone shows only the
// first page of a PDF inside a page, and all of it in a tab of its own.
//
// On the link, before modal#open:
//   data-controller="modal resume-window"
//   data-action="click->resume-window#fill click->modal#open"
//   data-modal-id="resume-window"
//   data-resume-window-kind-value="pdf" or "image"
//   data-resume-window-title-value="Résumé"
export default class extends Controller {
    static values = { kind: String, title: String }

    fill(event) {
        const sheet = document.getElementById(this.element.dataset.modalId)
        const frame = sheet?.querySelector("[data-resume-frame]")
        const phone = window.matchMedia("(max-width: 639px)").matches
        if (!frame || (phone && this.kindValue === "pdf") || event.metaKey || event.ctrlKey || event.shiftKey) {
            // The link opens its tab; the window stays shut.
            event.stopImmediatePropagation()
            return
        }

        const url = this.element.href
        if (frame.dataset.showing !== url) {
            const shown = this.kindValue === "image" ? document.createElement("img") : document.createElement("iframe")
            if (this.kindValue === "image") {
                shown.src = url
                shown.alt = this.titleValue
                shown.className = "block w-full h-auto"
            } else {
                shown.src = `${url}#view=FitH&navpanes=0`
                shown.title = this.titleValue
                shown.className = "block w-full h-full border-0"
            }
            frame.classList.toggle("h-[72vh]", this.kindValue !== "image")
            frame.replaceChildren(shown)
            frame.dataset.showing = url
        }
        const title = sheet.querySelector("h3")
        if (title && this.hasTitleValue) title.textContent = this.titleValue
        sheet.querySelectorAll("a[data-resume-open]").forEach(link => { link.href = url })
    }
}
