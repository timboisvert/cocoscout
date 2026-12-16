import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// The windows My Profile opens (profile/_windows): changing the public
// profile's address, changing the email address, sharing, adding or editing a
// link, and moving a headshot in its frame. Each is a shared sheet, opened here by its id.
// A person's page on IMDb, or its number alone. Social (the model) is what decides; this says so before it is sent.
const IMDB_PAGE = /^((https?:\/\/)?([\w-]+\.)*imdb\.com\/([a-z]{2}(-[a-z]+)?\/)?name\/)?nm\d{5,10}([/?#].*)?$|^(https?:\/\/)?(www\.)?imdb\.me\/[\w.-]+([/?#].*)?$/i

const WINDOWS = {
    address: "profile-change-address",
    email: "profile-change-email",
    share: "profile-share",
    addLink: "profile-add-link",
    editLink: "profile-edit-link",
    frame: "profile-headshot-frame"
}

export default class extends Controller {
    connect() {
        this.keyHandler = this.handleKeydown.bind(this)
    }

    disconnect() {
        document.removeEventListener("keydown", this.keyHandler)
    }

    handleKeydown(event) {
        if (event.key === "Escape") this.closeModal()
    }

    openChangeUrl(event) {
        this.open(event, WINDOWS.address)
    }

    openChangeEmail(event) {
        this.open(event, WINDOWS.email)
    }

    openShare(event) {
        this.open(event, WINDOWS.share)
    }

    openAddSocial(event) {
        const sheet = document.getElementById(WINDOWS.addLink)
        sheet?.querySelector("form")?.reset()
        this.redraw(sheet)
        this.open(event, WINDOWS.addLink)
    }

    // A link's menu, Edit link: the window opens holding that link.
    openEditSocial(event) {
        const { socialId, socialPlatform, socialHandle, socialName } = event.currentTarget.dataset
        const sheet = document.getElementById(WINDOWS.editLink)
        if (!sheet) return
        sheet.querySelector("#edit-social-id").value = socialId
        sheet.querySelector("select").value = socialPlatform
        sheet.querySelector("[data-social-form-target='handle']").value = socialHandle
        sheet.querySelector("[data-social-form-target='name']").value = socialName || ""
        this.redraw(sheet)
        this.open(event, WINDOWS.editLink)
    }

    // A headshot's menu, Move it in its frame: the window opens holding that photo (headshot_frame_controller).
    openFrame(event) {
        const sheet = document.getElementById(WINDOWS.frame)
        const { frameUrl, picture, frameLeft, frameTop, frameWidth } = event.currentTarget.dataset
        this.open(event, WINDOWS.frame)
        sheet?.querySelector("[data-controller~='headshot-frame']")?.dispatchEvent(new CustomEvent("headshot-frame:show", {
            detail: { url: frameUrl, picture, left: frameLeft, top: frameTop, width: frameWidth }
        }))
    }

    // It was saved: the window closes. One that was not stays open and says so.
    frameSaved(event) {
        if (event.detail?.success) this.closeModal()
    }

    // A link's menu, Remove link: asks first, then sends the row's own form.
    async removeSocial(event) {
        event.preventDefault()
        const { formId, linkName } = event.currentTarget.dataset
        const form = document.getElementById(formId)
        if (!form) return
        if (!(await confirmDialog({ title: "Remove this link?", message: `${linkName || "This link"} comes off your profile.`, confirmText: "Remove" }))) return
        form.requestSubmit()
    }

    // Add link, or Save: a link with nothing in it is not sent, and the window says what is missing.
    checkLink(event) {
        const form = event.currentTarget
        const error = form.querySelector("[data-link-error]")
        const handle = form.querySelector("[data-social-form-target='handle']")
        const name = form.querySelector("[data-social-form-target='name']")
        const named = !form.querySelector("[data-social-form-target='nameField']").classList.contains("hidden")
        let missing = null
        if (named && !name.value.trim()) missing = [ name, "Enter what the link says." ]
        else if (form.querySelector("select").value === "imdb" && !IMDB_PAGE.test(handle.value.trim())) missing = [ handle, "Enter the address of your own page on IMDb, like imdb.com/name/nm0000000." ]
        else if (!handle.value.trim()) missing = [ handle, named ? "Enter the address." : "Enter the username." ]
        if (error) {
            error.hidden = !missing
            error.textContent = missing ? missing[1] : ""
        }
        if (!missing) return
        event.preventDefault()
        missing[0].focus()
    }

    // Another kind of link was chosen: what was said about the last kind no longer holds.
    linkKindChanged(event) {
        const error = event.currentTarget.form?.querySelector("[data-link-error]")
        if (error) error.hidden = true
    }

    // The link was saved: its window closes. One that was not stays open with its fields.
    linkSaved(event) {
        if (event.detail?.success) this.closeModal()
    }

    closeModal(event) {
        if (event) event.preventDefault()
        Object.values(WINDOWS).forEach(id => document.getElementById(id)?.classList.add("hidden"))
        document.removeEventListener("keydown", this.keyHandler)
        const opener = this.opener
        this.opener = null
        if (opener?.isConnected) opener.focus({ preventScroll: true })
    }

    // ---- how the above is done

    open(event, id) {
        event.preventDefault()
        const sheet = document.getElementById(id)
        if (!sheet) return
        // Pressed in a row's menu: the keyboard goes back to that menu's button when the window closes.
        const pressed = event.currentTarget
        this.opener = pressed.closest("[data-row-actions]")?.querySelector("button[aria-haspopup]") || (pressed.offsetParent ? pressed : null)
        // A menu's own sheet, on a phone, has done its job.
        pressed.closest("[data-sheet]")?.classList.add("hidden")
        const error = sheet.querySelector("[data-link-error]")
        if (error) error.hidden = true
        sheet.classList.remove("hidden")
        document.addEventListener("keydown", this.keyHandler)
        setTimeout(() => {
            const first = sheet.querySelector("[data-window-first]")
            first?.focus()
            if (first?.readOnly) first.select()
        }, 50)
    }

    // The link windows' label, placeholder, and name field go with the chosen platform.
    redraw(sheet) {
        sheet?.querySelector("select")?.dispatchEvent(new Event("change", { bubbles: true }))
    }
}
