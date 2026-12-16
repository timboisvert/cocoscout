import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = ["locationSelect", "inPersonContainer", "onlineContainer", "isOnlineField", "toggleLink", "toggleLinkText", "spaceContainer", "spaceSelect"]
    static values = { eventType: String, spaces: Object }

    connect() {
        // Initialize location type visibility based on current selection
        this.initializeLocationType()
        this.addedHandler = (event) => this.added(event)
        this.element.addEventListener("venue-finder:saved", this.addedHandler)
    }

    disconnect() { this.element.removeEventListener("venue-finder:saved", this.addedHandler) }

    initializeLocationType() {
        // Check if we have the necessary targets
        if (!this.hasIsOnlineFieldTarget || !this.hasInPersonContainerTarget) {
            return
        }

        // Show/hide based on the hidden field value
        if (this.isOnlineFieldTarget.value === "true" || this.isOnlineFieldTarget.value === "1") {
            this.showOnlineFields()
        } else {
            this.showInPersonFields()
        }
    }

    toggleLocationType(event) {
        event.preventDefault()

        // Toggle the hidden field value
        const currentValue = this.isOnlineFieldTarget.value === "true" || this.isOnlineFieldTarget.value === "1"

        if (currentValue) {
            // Currently online, switch to in-person
            this.isOnlineFieldTarget.value = "false"
            this.showInPersonFields()
        } else {
            // Currently in-person, switch to online
            this.isOnlineFieldTarget.value = "true"
            this.showOnlineFields()
        }
    }

    showInPersonFields() {
        if (this.hasInPersonContainerTarget) {
            this.inPersonContainerTarget.classList.remove("hidden")
        }
        if (this.hasOnlineContainerTarget) {
            this.onlineContainerTarget.classList.add("hidden")
        }
        // Update link text
        if (this.hasToggleLinkTextTarget) {
            const eventType = this.eventTypeValue || "event"
            this.toggleLinkTextTarget.textContent = `Host ${eventType} online`
        }
    }

    showOnlineFields() {
        if (this.hasInPersonContainerTarget) {
            this.inPersonContainerTarget.classList.add("hidden")
        }
        if (this.hasOnlineContainerTarget) {
            this.onlineContainerTarget.classList.remove("hidden")
        }
        // Update link text
        if (this.hasToggleLinkTextTarget) {
            const eventType = this.eventTypeValue || "event"
            this.toggleLinkTextTarget.textContent = `Host ${eventType} in person`
        }
    }

    // The window that adds a location (shared/_venue_finder) says when it is done.
    openModal(event) {
        event.preventDefault()
        this.finder?.dispatchEvent(new CustomEvent("venue-finder:open"))
    }

    get finder() { return this.element.querySelector("[data-controller~='venue-finder']") }

    // The location is in the list and chosen, with its rooms.
    added(event) {
        const { id, name, rooms } = event.detail
        const select = this.locationSelectTarget
        let option = [...select.options].find((one) => one.value === String(id))
        if (!option) {
            option = new Option(name, id)
            select.add(option)
        }
        select.value = String(id)
        // location-toggle, on the forms that have it, lists the rooms itself.
        if (rooms) select.dispatchEvent(new CustomEvent("location:rooms", { detail: { id, rooms }, bubbles: true }))
        if (rooms && this.hasSpaceSelectTarget) this.spacesValue = { ...this.spacesValue, [id]: rooms }
        select.dispatchEvent(new Event("change", { bubbles: true }))
    }

    handleLocationChange(event) {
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

        if (this.hasSpaceContainerTarget) {
            this.spaceContainerTarget.classList.toggle("hidden", spaces.length === 0)
        }
    }
}

