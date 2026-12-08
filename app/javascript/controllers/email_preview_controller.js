import { Controller } from "@hotwired/stimulus"

// The preview window of writing an email (the redesign's page 19). Its body
// (the inbox's lines, and the email on a computer and on a phone) is drawn
// by the server each time the window opens or a choice changes (with a
// name or without one, and the Dark mode switch), so it is always the draft
// as it is saved. On the Design step the editor saves what is waiting first.
export default class extends Controller {
    static targets = ["body", "choice", "dark"]
    static values = { url: String }

    connect() {
        // The Dark mode switch starts off, so the preview opens light.
        this.choices = { dark: this.hasDarkTarget && this.darkTarget.checked ? "1" : "", name: "with" }
        this.window = this.element.closest("[data-controller~='modal']")
        this.shown = false
        this.watcher = new MutationObserver(() => this.seen())
        if (this.window) this.watcher.observe(this.window, { attributes: true, attributeFilter: ["class"] })
    }

    disconnect() {
        this.watcher.disconnect()
    }

    // The window was opened or closed (the modal shows it by its class).
    seen() {
        const open = !this.window.classList.contains("hidden")
        if (open && !this.shown) this.draw()
        this.shown = open
    }

    choose(event) {
        event.preventDefault()
        const { name, value } = event.currentTarget.dataset
        this.choices[name] = value
        this.choiceTargets.forEach(pill => {
            const on = this.choices[pill.dataset.name] === pill.dataset.value
            pill.classList.toggle("bg-pink-500", on)
            pill.classList.toggle("text-white", on)
            pill.classList.toggle("bg-gray-100", !on)
            pill.classList.toggle("text-gray-700", !on)
            pill.classList.toggle("hover:bg-gray-200", !on)
            pill.setAttribute("aria-pressed", String(on))
        })
        this.draw()
    }

    // The Dark mode switch: on draws the email as a dark mail app shows it.
    dark(event) {
        this.choices.dark = event.currentTarget.checked ? "1" : ""
        this.draw()
    }

    async draw() {
        const turn = (this.turn = (this.turn || 0) + 1)
        await this.saved()
        const url = new URL(this.urlValue, window.location.origin)
        if (this.choices.dark) url.searchParams.set("dark", "1")
        url.searchParams.set("name", this.choices.name)
        try {
            const response = await fetch(url, { headers: { "Accept": "text/html" }, credentials: "same-origin" })
            if (turn !== this.turn) return
            if (!response.ok) throw new Error("not drawn")
            this.bodyTarget.innerHTML = await response.text()
        } catch (_error) {
            if (turn === this.turn) this.bodyTarget.innerHTML = '<p class="text-sm text-gray-600">The preview could not be drawn. Check your connection, then open it again.</p>'
        }
    }

    // On the Design step, what was just typed is saved before it is drawn.
    async saved() {
        const editor = document.querySelector("[data-controller~='email-editor']")
        const controller = editor && this.application.getControllerForElementAndIdentifier(editor, "email-editor")
        if (controller) await controller.saveNow()
    }
}
