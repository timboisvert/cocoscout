import { Controller } from "@hotwired/stimulus"

// A show's own picture for one item on its Visual Assets (ShowAssets), under
// the one override switch (manage/ticketing/own_switch). On, the box's
// fields come to life, so a picture can be chosen. Off with a picture of its
// own already kept, the switch stays on and the confirm for going back to
// the production's opens: a kept file is only taken away on a yes.
export default class extends Controller {
    static targets = ["switch", "fields", "removeTrigger"]
    static values = { own: Boolean }

    connect() {
        this.apply()
    }

    toggle() {
        if (!this.switchTarget.checked && this.ownValue && this.hasRemoveTriggerTarget) {
            this.switchTarget.checked = true
            this.removeTriggerTarget.click()
        }
        this.apply()
    }

    apply() {
        if (!this.hasSwitchTarget) return

        const on = this.switchTarget.checked
        this.fieldsTargets.forEach((fieldset) => { fieldset.disabled = !on })
    }
}
