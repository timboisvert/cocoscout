import { Controller } from "@hotwired/stimulus"

// A page that opens with one of its sheets (shared/_sheet) up.
export default class extends Controller {
    static values = { id: String }

    connect() { document.getElementById(this.idValue)?.classList.remove("hidden") }
}
