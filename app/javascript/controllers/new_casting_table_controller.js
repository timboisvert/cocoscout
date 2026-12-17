import { Controller } from "@hotwired/stimulus"

// The new casting table window: the dates and pools follow the production.
export default class extends Controller {
  static targets = ["production", "options"]
  static values = { url: String }

  connect() { this.load() }

  async load() {
    const optionsTarget = this.optionsTarget
    const response = await fetch(`${this.urlValue}?production_id=${encodeURIComponent(this.productionTarget.value)}`, { headers: { "X-Requested-With": "XMLHttpRequest" } }).catch(() => null)
    optionsTarget.innerHTML = response?.ok ? await response.text() : '<p class="text-[15px] text-gray-600">The dates could not be loaded. Check your connection and try again.</p>'
  }
}
