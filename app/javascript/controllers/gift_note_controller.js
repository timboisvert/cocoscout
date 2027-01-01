import { Controller } from "@hotwired/stimulus"

// "Send these tickets as a gift" at checkout (ticket_checkouts/_gift):
// while the box is checked, the line under the buyer's own email says the
// receipt comes there, since the tickets go to someone else. The two lines
// sit outside the gift card, under the buyer's email, each marked
// data-gift-note="tickets" or "receipt".
export default class extends Controller {
    static targets = ["box"]

    connect() {
        this.update()
    }

    update() {
        const gift = this.boxTarget.checked
        document.querySelectorAll("[data-gift-note]").forEach((line) => {
            line.hidden = (line.dataset.giftNote === "receipt") !== gift
        })
    }
}
