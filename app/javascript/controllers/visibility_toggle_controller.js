import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static values = {
        url: String,
        field: String
    }

    async toggle(event) {
        const checkbox = event.target
        const value = checkbox.checked ? "1" : "0"

        try {
            const response = await fetch(this.urlValue, {
                method: 'PATCH',
                headers: {
                    'Content-Type': 'application/json',
                    'X-CSRF-Token': document.querySelector('[name="csrf-token"]').content,
                    'Accept': 'text/vnd.turbo-stream.html, application/json'
                },
                body: JSON.stringify({
                    field: this.fieldValue,
                    value: value
                })
            })

            if (!response.ok) {
                // Revert checkbox on error
                checkbox.checked = !checkbox.checked
                return
            }

            // What the page says about the public profile, which a switch can open or close.
            if ((response.headers.get("Content-Type") || "").includes("turbo-stream")) {
                window.Turbo.renderStreamMessage(await response.text())
            }
        } catch (error) {
            // Revert checkbox on error
            checkbox.checked = !checkbox.checked
        }
    }
}
