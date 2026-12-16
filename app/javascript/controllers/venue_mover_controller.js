import { Controller } from "@hotwired/stimulus"

// A row's "Move to another venue": tells the one window which row it is for.
export default class extends Controller {
    static values = { what: String, item: String, name: String }

    fill() {
        const form = document.getElementById("move-item-form")
        form.elements.what.value = this.whatValue
        form.elements.item_id.value = this.itemValue
        form.querySelector("[data-move-name]").textContent = this.nameValue
    }
}
