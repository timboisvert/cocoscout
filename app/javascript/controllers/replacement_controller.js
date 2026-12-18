import { Controller } from "@hotwired/stimulus"

// Finding a replacement: what can take the spot chooses who is listed and
// what the invitation says. The message follows the choice until someone
// changes its words.
export default class extends Controller {
  static targets = ["rule", "kind", "kindRow", "terms", "preview", "subject", "body", "people", "person", "becomes", "submit"]
  static values = { peopleUrl: String, drafts: Object, words: Object, spot: String, everyone: Boolean }

  connect() {
    this.edited = false
    this.count()
    // The editor fills itself in after the page's scripts start
    this.draw()
    this.element.addEventListener("trix-initialize", () => this.draw(), { once: true })
  }

  get rule() { return this.ruleTargets.find((one) => one.checked)?.value }
  get kindName() { return this.hasKindTarget && this.kindTarget.value ? this.kindTarget.selectedOptions[0].text : "" }

  choose() {
    if (this.hasKindRowTarget) this.kindRowTarget.hidden = this.rule !== "does"
    const key = this.hasTermsTarget ? (this.termsTargets.find((one) => one.checked)?.value === "1" ? "together" : "separately") : this.rule
    const draft = this.draftsValue[key]
    if (draft && !this.edited && this.hasBodyTarget) {
      this.subjectTarget.value = draft.subject
      this.loading = true
      this.bodyTarget.editor?.loadHTML(draft.body)
      this.loading = false
    }
    this.draw()
    if (this.hasRuleTarget) this.list()
  }

  edit() {
    if (!this.loading) this.edited = true
    this.draw()
  }

  // What they'll read: the message with its words filled in
  draw() {
    if (!this.hasPreviewTarget || !this.hasBodyTarget) return
    const words = { ...this.wordsValue, spot: this.kindName || this.wordsValue.spot }
    const safe = (text) => String(text ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c])
    // shows_list is the app's own line breaks between dates
    const fill = (html) => html.replace(/\{\{\s*(\w+)\s*\}\}/g, (all, key) => (key in words ? (key === "shows_list" ? words[key] : safe(words[key])) : all))
    this.previewTarget.innerHTML = fill(this.bodyTarget.value || "")
  }

  everyone() {
    this.everyoneValue = true
    this.list()
  }

  async list() {
    const chosen = new Set(this.personTargets.filter((one) => one.checked).map((one) => one.value))
    const asked = new URLSearchParams({ take: this.rule || "", take_label_id: this.hasKindTarget ? this.kindTarget.value : "" })
    if (this.everyoneValue) asked.set("everyone", "1")
    const peopleTarget = this.peopleTarget
    const response = await fetch(`${this.peopleUrlValue}?${asked}`, { headers: { "X-Requested-With": "XMLHttpRequest" } }).catch(() => null)
    if (!response?.ok) return
    peopleTarget.innerHTML = await response.text()
    this.personTargets.forEach((one) => { one.checked = chosen.has(one.value) })
    this.count()
  }

  selectAvailable() {
    this.personTargets.forEach((one) => { if ("available" in one.dataset) one.checked = true })
    this.count()
  }

  count() {
    if (!this.hasSubmitTarget) return
    const chosen = this.personTargets.filter((one) => one.checked)
    const button = this.submitTarget.querySelector("button")
    button.disabled = chosen.length === 0
    button.classList.toggle("opacity-50", chosen.length === 0)
    button.querySelector("span").textContent = chosen.length === 0 ? "Invite people" : `Invite ${chosen.length} ${chosen.length === 1 ? "person" : "people"}`
    const first = chosen.find((one) => one.dataset.kind)
    this.becomesTarget.textContent = first ? `When ${first.dataset.name} accepts, ${this.spotValue.split(" · ")[0]} becomes “${first.dataset.kind}” on this date.` : ""
  }
}
