import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = ["inPersonRadio", "onlineRadio", "inPersonFields", "onlineFields", "locationSelect", "spaceFields", "spaceSelect", "announcedRadio", "announcedFields"]
    static values = { spaces: Object }

    connect() {
        // A location that was just added brings its rooms.
        this.roomsHandler = ({ detail }) => { this.spacesValue = { ...this.spacesValue, [detail.id]: detail.rooms } }
        this.element.addEventListener("location:rooms", this.roomsHandler)
    }

    disconnect() { this.element.removeEventListener("location:rooms", this.roomsHandler) }

    // At a location, online, or to be announced.
    toggle() {
        const online = this.onlineRadioTarget.checked
        const announced = this.hasAnnouncedRadioTarget && this.announcedRadioTarget.checked
        this.inPersonFieldsTarget.classList.toggle("hidden", online || announced)
        this.onlineFieldsTarget.classList.toggle("hidden", !online)
        if (this.hasAnnouncedFieldsTarget) this.announcedFieldsTarget.classList.toggle("hidden", !announced)
    }

    locationChanged() {
        this.updateSpaceOptions()
    }

    // Rebuild the space/room dropdown for the currently selected location.
    // Hidden entirely when the location has no spaces defined.
    updateSpaceOptions() {
        if (!this.hasSpaceSelectTarget || !this.hasLocationSelectTarget) return

        const locationId = this.locationSelectTarget.value
        const spaces = (this.spacesValue || {})[locationId] || []
        const select = this.spaceSelectTarget
        const previous = select.value

        select.innerHTML = ""
        const blank = document.createElement("option")
        blank.value = ""
        blank.textContent = "Entire venue"
        select.appendChild(blank)

        spaces.forEach(space => {
            const option = document.createElement("option")
            option.value = space.id
            option.textContent = space.name
            if (String(space.id) === previous) option.selected = true
            select.appendChild(option)
        })

        if (this.hasSpaceFieldsTarget) {
            this.spaceFieldsTarget.classList.toggle("hidden", spaces.length === 0)
        }
    }
}
