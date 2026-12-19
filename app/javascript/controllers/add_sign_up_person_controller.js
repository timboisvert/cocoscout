import { Controller } from "@hotwired/stimulus"

// Adding someone to a sign-up's spot from its page. The shared People Picker
// (shared/_people_picker, id "sign-up-picker") finds them; this registers
// them in the spot the row's button named.
export default class extends Controller {
    static values = {
        registerUrl: String,
        pickerId: { type: String, default: "sign-up-picker" }
    }

    // An open spot's Add someone.
    open(event) {
        event.preventDefault()
        event.stopPropagation()
        const { slotId, slotName } = event.currentTarget.dataset
        const title = slotName ? `Add someone to spot ${slotName}` : "Add someone"
        window.dispatchEvent(new CustomEvent("people-picker:open", { detail: { id: this.pickerIdValue, title, context: { slot_id: slotId } } }))
    }

    // people-picker:pick from the sheet: a form posted the usual way, so the
    // page comes back with what happened.
    picked(event) {
        const pick = event.detail
        if (pick.picker !== this.pickerIdValue || pick.type !== "Person" || !pick.context?.slot_id) return
        const form = document.createElement("form")
        form.method = "post"
        form.action = this.registerUrlValue
        form.hidden = true
        const fields = {
            authenticity_token: document.querySelector('meta[name="csrf-token"]').content,
            slot_id: pick.context.slot_id,
            person_id: pick.id
        }
        for (const [name, value] of Object.entries(fields)) {
            const input = document.createElement("input")
            input.type = "hidden"
            input.name = name
            input.value = value
            form.appendChild(input)
        }
        document.body.appendChild(form)
        form.requestSubmit()
    }
}
