import { Controller } from "@hotwired/stimulus"

// The main headshot at the top of My profile. The picture is the control:
// press it, or drop a photo on it, and that photo is saved as the main
// headshot. The page is then drawn again, so the picture, the box at the
// bottom left, and the list of what is left all show it.
export default class extends Controller {
    static targets = ["frame", "input", "busy", "error"]
    static values = { url: String, scope: { type: String, default: "person" } }

    choose() {
        if (this.sending) return
        this.inputTarget.click()
    }

    chosen() {
        const file = this.inputTarget.files[0]
        this.inputTarget.value = ""
        if (file) this.send(file)
    }

    over(event) {
        if (!Array.from(event.dataTransfer?.types || []).includes("Files")) return
        event.preventDefault()
        this.frameTarget.classList.add("ring-4", "ring-pink-300")
    }

    leave() {
        this.frameTarget.classList.remove("ring-4", "ring-pink-300")
    }

    drop(event) {
        event.preventDefault()
        this.leave()
        const file = event.dataTransfer?.files?.[0]
        if (file) this.send(file)
    }

    async send(file) {
        if (this.sending) return
        if (!["image/jpeg", "image/png"].includes(file.type)) {
            return this.say("Choose a JPG or PNG photo.")
        }
        this.say(null)
        this.sending = true
        this.busyTarget.hidden = false

        const key = `${this.scopeValue}[profile_headshots_attributes][0]`
        const body = new FormData()
        body.append(`${key}[image]`, file)
        body.append(`${key}[category]`, "theatrical")
        body.append(`${key}[is_primary]`, "1")

        try {
            const response = await fetch(this.urlValue, {
                method: "PATCH",
                body,
                headers: {
                    "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "",
                    "Accept": "application/json"
                },
                credentials: "same-origin"
            })
            const answer = await response.json().catch(() => ({}))
            if (!response.ok || !answer.success) {
                throw new Error((answer.errors || []).join(" ") || "That photo could not be saved. Try another one.")
            }
            window.Turbo.visit(window.location.href, { action: "replace" })
        } catch (error) {
            this.sending = false
            this.busyTarget.hidden = true
            this.say(error.message || "That photo could not be saved. Try another one.")
        }
    }

    say(message) {
        this.errorTarget.textContent = message || ""
        this.errorTarget.hidden = !message
    }
}
