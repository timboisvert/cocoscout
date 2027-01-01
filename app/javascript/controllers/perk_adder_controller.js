import { Controller } from "@hotwired/stimulus"

// The level's window, "What you do for its members" (Memberships → Levels):
// Add a perk opens a field in the window; Add (or Enter in the field) puts
// the new perk in the list as a checked box, and it's saved with the level
// to the organization's Perks list. Nothing else in the window is lost.
export default class extends Controller {
    static targets = ["list", "form", "input", "opener"]
    static values = { name: String, boxClass: String }

    open() {
        this.formTarget.classList.remove("hidden")
        this.openerTarget.classList.add("hidden")
        this.inputTarget.focus()
    }

    add(event) {
        // Enter here adds the perk; it doesn't save the level.
        event.preventDefault()
        const words = this.inputTarget.value.replace(/\s+/g, " ").trim()
        if (!words) return
        const already = [...this.listTarget.querySelectorAll("label")].find((label) => label.textContent.trim().toLowerCase() === words.toLowerCase())
        if (already) {
            already.querySelector("input[type=checkbox]").checked = true
        } else {
            const label = document.createElement("label")
            label.className = "flex items-start gap-2.5 py-1.5 cursor-pointer"
            const box = document.createElement("input")
            box.type = "checkbox"
            box.name = this.nameValue
            box.value = words
            box.checked = true
            box.className = this.boxClassValue
            const text = document.createElement("span")
            text.className = "text-sm text-gray-900"
            text.textContent = words
            label.append(box, text)
            this.listTarget.append(label)
            this.listTarget.classList.remove("hidden")
        }
        this.inputTarget.value = ""
        this.inputTarget.focus()
    }
}
