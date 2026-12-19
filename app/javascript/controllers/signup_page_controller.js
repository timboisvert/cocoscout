import { Controller } from "@hotwired/stimulus"

// A sign-up's page (1.5.3). A person's dot menu opens a window: What they
// do, talent pools, and casting are loaded when opened (their sheet comes
// from the server, already open); moving and canceling a spot use the
// page's own windows, pointed at that person.
export default class extends Controller {
    static targets = ["window"]

    async load({ params: { url } }) {
        this.windowTarget.innerHTML = ""
        try {
            const response = await fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } })
            if (!response.ok) throw new Error(response.status)
            this.windowTarget.innerHTML = await response.text()
            this.windowTarget.querySelector("input[type=search], input[type=text], select")?.focus()
        } catch {
            this.windowTarget.innerHTML = '<p class="fixed bottom-4 left-1/2 -translate-x-1/2 z-50 rounded-lg bg-gray-900 px-4 py-3 text-sm text-white shadow-lg" role="alert">This couldn’t be opened. Check your connection and try again.</p>'
        }
    }

    // Move to another spot, and Cancel this spot: the window's form is
    // pointed at this person's spot, and their name is put in its words.
    move(event) { this.point("move-spot", event.params) }
    cancel(event) { this.point("cancel-spot", event.params) }

    // Take attendance: the shared attendance window on this page, whose
    // own button is hidden; the dot menu presses it.
    attendance() {
        document.querySelector("#sign-up-attendance [data-action~='click->attendance-modal#openModal']")?.click()
    }

    point(id, { url, name }) {
        const sheet = document.getElementById(id)
        if (!sheet) return
        sheet.querySelector("form").action = url
        sheet.querySelectorAll("[data-who]").forEach(el => { el.textContent = name })
        sheet.classList.remove("hidden")
    }
}
