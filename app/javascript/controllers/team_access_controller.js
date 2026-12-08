import { Controller } from "@hotwired/stimulus"

// What a person does on an organization's team (manage/team/_role_choices):
// Manager, or one or more roles. Ticking Manager unticks the roles and
// locks them. On a person's access sheet
// (manage/productions/_permissions_content) there is also the grid of
// None / View / Manage under "Fine-tune": it shows what the ticked roles
// give, each section at the most any role gives it, and a line changed by
// hand stays changed until "Back to what the roles give". Save PATCHes
// update_access and reloads the People page. On the invitation sheet there
// is no grid and nothing to save here: the boxes go with the form.
export default class extends Controller {
  static targets = ["manager", "role", "radio", "grid", "toggle", "reset", "tuneNote", "status", "save"]
  static values = { grids: Object, viewer: Object, url: String, fineTuned: Boolean }

  static rank = { none: 0, view: 1, manage: 2 }

  pickManager() {
    const manager = this.managerTarget.checked
    this.roleTargets.forEach((box) => {
      if (manager) box.checked = false
      box.disabled = manager
    })
    this.fineTunedValue = false
    this.fillGrid()
  }

  pickRole() {
    // Ticking a role starts from what the roles give again.
    this.fineTunedValue = false
    this.fillGrid()
  }

  pickLevel() {
    this.fineTunedValue = !this.same(this.currentGrants(), this.givenGrants())
    this.showTuned()
  }

  resetGrid() {
    this.fineTunedValue = false
    this.fillGrid()
  }

  toggleGrid() {
    if (!this.hasGridTarget) return
    const hidden = this.gridTarget.classList.toggle("hidden")
    this.toggleTarget.textContent = hidden ? "Show sections" : "Hide sections"
  }

  // The grid as the ticked boxes give it.
  fillGrid() {
    if (!this.hasGridTarget) return
    const manager = this.managerTarget.checked
    const given = this.givenGrants()
    this.radioTargets.forEach((radio) => {
      const section = this.sectionOf(radio)
      radio.checked = given[section] === radio.value
      radio.disabled = manager || (section === "productions" && radio.value === "none")
    })
    this.showTuned()
  }

  showTuned() {
    if (this.hasResetTarget) this.resetTarget.classList.toggle("hidden", !this.fineTunedValue)
    if (this.hasTuneNoteTarget) {
      this.tuneNoteTarget.textContent = this.fineTunedValue
        ? "Changed by hand from what the roles give."
        : "Section by section, for the rare case a role doesn't fit."
    }
    if (this.hasStatusTarget) this.statusTarget.textContent = ""
  }

  // Enter anywhere on the sheet saves it.
  saveOnEnter(event) {
    if (event.target.closest("button, a")) return
    event.preventDefault()
    this.save()
  }

  async save() {
    if (!this.hasSaveTarget || this.saveTarget.disabled) return
    const manager = this.managerTarget.checked
    const body = { manager: manager, roles: this.tickedRoles() }
    if (!manager && this.fineTunedValue) body.grants = this.currentGrants()
    this.saveTarget.disabled = true
    if (this.hasStatusTarget) this.statusTarget.textContent = "Saving…"
    try {
      const response = await fetch(this.urlValue, {
        method: "PATCH",
        headers: {
          "Content-Type": "application/json",
          "Accept": "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content,
          "X-Requested-With": "XMLHttpRequest"
        },
        body: JSON.stringify(body)
      })
      if (!response.ok) throw new Error("save failed")
      window.location.reload()
    } catch (e) {
      this.saveTarget.disabled = false
      if (this.hasStatusTarget) this.statusTarget.textContent = "That didn't save. Try again."
    }
  }

  tickedRoles() {
    return this.roleTargets.filter((box) => box.checked).map((box) => box.value)
  }

  // What the ticked boxes give: everything for a manager, each section at
  // the most any ticked role gives it, or what a plain viewer reads.
  givenGrants() {
    const sections = Object.keys(this.viewerValue)
    if (this.managerTarget.checked) return Object.fromEntries(sections.map((s) => [s, "manage"]))
    const roles = this.tickedRoles()
    if (roles.length === 0) return { ...this.viewerValue }
    const rank = this.constructor.rank
    const given = Object.fromEntries(sections.map((s) => [s, s === "productions" ? "view" : "none"]))
    roles.forEach((role) => {
      const grid = this.gridsValue[role] || {}
      sections.forEach((s) => { if (rank[grid[s] || "none"] > rank[given[s]]) given[s] = grid[s] })
    })
    return given
  }

  currentGrants() {
    const grants = {}
    this.radioTargets.forEach((radio) => { if (radio.checked) grants[this.sectionOf(radio)] = radio.value })
    return grants
  }

  sectionOf(radio) {
    return radio.name.replace(/^grants\[(.+)\]$/, "$1")
  }

  same(a, b) {
    const keys = new Set([...Object.keys(a), ...Object.keys(b)])
    for (const k of keys) if ((a[k] || "none") !== (b[k] || "none")) return false
    return true
  }
}
