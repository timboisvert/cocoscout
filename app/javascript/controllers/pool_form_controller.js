import { Controller } from "@hotwired/stimulus"

// The form for a talent pool: each answer's own questions show under it, the
// number of people who match keeps up with the pills, and productions are
// handed over by the production selector.
export default class extends Controller {
  static targets = ["form", "extras", "matches", "productions", "production", "blank"]
  static values = { matchUrl: String, sheet: String }

  connect() { if (this.checked("who") === "match") this.count() }

  checked(name) { return this.formTarget.querySelector(`input[name="${name}"]:checked`)?.value }

  changed() {
    this.extrasTargets.forEach(extra => {
      const [name, value] = extra.dataset.for.split(":")
      extra.classList.toggle("hidden", this.checked(name) !== value)
    })
    if (this.checked("who") === "match") this.count()
  }

  // The lists changed: after the pills are redrawn.
  recount() { if (this.hasMatchesTarget) setTimeout(() => this.count()) }

  async count() {
    const params = new URLSearchParams()
    this.formTarget.querySelectorAll('input[name="does[]"]:checked, input[name="good_for[]"]:checked').forEach(box => params.append(box.name, box.value))
    if (![...params].length) { this.matchesTarget.textContent = ""; return }
    const asked = this.asked = params.toString()
    const response = await fetch(`${this.matchUrlValue}?${asked}`, { headers: { Accept: "application/json" } })
    if (!response.ok || asked !== this.asked) return
    this.matchesTarget.textContent = (await response.json()).words
  }

  // --- the productions
  choosing() {
    this.adding = true
    this.tellSelector()
  }

  addProduction(event) {
    // Several of these forms can be on one page; only the open one asked.
    if (!this.adding) return
    this.adding = false
    const { id, name } = event.detail
    if (this.ids().includes(id)) return
    const holder = document.createElement("div")
    holder.innerHTML = this.blankTarget.innerHTML.replaceAll("PRODUCTION_ID", id)
    const row = holder.firstElementChild
    row.querySelector("[data-production-name]").textContent = name
    this.productionsTarget.append(row)
    this.settle()
  }

  removeProduction(event) {
    const { productionId } = event.currentTarget.dataset
    this.productionTargets.find(row => row.dataset.productionId === productionId)?.remove()
    this.settle()
  }

  ids() { return this.productionsTarget ? [...this.productionsTarget.querySelectorAll("[data-production-id][data-pool-form-target]")].map(row => row.dataset.productionId) : [] }
  settle() { this.productionsTarget.classList.toggle("hidden", !this.ids().length) }
  tellSelector() { window.dispatchEvent(new CustomEvent("production-selector:added", { detail: { ids: this.ids() } })) }
}
