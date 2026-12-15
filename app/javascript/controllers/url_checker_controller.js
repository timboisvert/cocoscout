import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = ["input", "checkButton", "updateButton", "message", "form"]
    static values = {
        checkUrl: String
    }

    connect() {
        this.updateButtonTarget.style.display = 'none'
        this.messageTarget.classList.add('hidden')
    }

    inputChanged() {
        // Reset state when input changes
        this.updateButtonTarget.style.display = 'none'
        this.checkButtonTarget.style.display = ''
        this.messageTarget.classList.add('hidden')
        this.checkButtonTarget.disabled = false
    }

    preventEnterSubmit(event) {
        if (event.key === 'Enter') {
            event.preventDefault()
            // Once the address was checked and is free, Enter changes it. The button is
            // hidden by its style, so that is what is asked (asking its classes always
            // said it was showing, and Enter changed the address unchecked).
            if (this.updateButtonTarget.style.display !== 'none') {
                this.formTarget.requestSubmit()
            } else {
                // Otherwise, trigger check availability
                this.checkAvailability(event)
            }
        }
    }

    async checkAvailability(event) {
        event.preventDefault()

        const proposedKey = this.inputTarget.value.trim()

        if (!proposedKey) {
            this.showMessage("Enter an address.", "error")
            return
        }

        // The button's own words come back after the check, whatever page it is on.
        const label = this.checkButtonTarget.querySelector("span") || this.checkButtonTarget
        this.checkWords ||= label.textContent
        this.checkButtonTarget.disabled = true
        label.textContent = "Checking..."

        try {
            const response = await fetch(this.checkUrlValue, {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'X-CSRF-Token': document.querySelector('[name="csrf-token"]')?.content || ""
                },
                body: JSON.stringify({ public_key: proposedKey })
            })

            const data = await response.json()

            if (data.available) {
                this.showMessage(data.message, "success")
                label.textContent = this.checkWords
                // Hidden by its style: the button's own classes (inline-flex) beat the hidden class, and both buttons showed.
                this.checkButtonTarget.style.display = 'none'
                this.updateButtonTarget.style.display = 'inline-flex'
            } else {
                this.showMessage(data.message, "error")
                this.checkButtonTarget.disabled = false
                label.textContent = this.checkWords
            }
        } catch (error) {
            this.showMessage("That could not be checked. Try again.", "error")
            this.checkButtonTarget.disabled = false
            label.textContent = this.checkWords
        }
    }

    showMessage(text, type) {
        this.messageTarget.classList.remove('hidden', 'text-green-700', 'bg-green-50', 'border-green-200', 'text-pink-700', 'bg-pink-50', 'border-pink-200')

        if (type === "success") {
            this.messageTarget.classList.add('text-green-700', 'bg-green-50', 'border-green-200')
        } else {
            this.messageTarget.classList.add('text-pink-700', 'bg-pink-50', 'border-pink-200')
        }

        this.messageTarget.textContent = text
        this.messageTarget.classList.remove('hidden')
    }

    submitForm(event) {
        event.preventDefault()
        this.formTarget.requestSubmit()
    }
}
