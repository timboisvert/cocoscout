import { Controller } from "@hotwired/stimulus"

// The person selector (shared/person_select): a form field that opens a
// sheet listing one source's people, 30 at a time A to Z, from
// Manage::PeoplePickerController#choose. Tapping a row chooses them (one
// person: in place of whoever was; several: on and off), and only the
// confirm button writes the choice into the form. Cancel, the close X,
// Escape, or the backdrop leave it as it was.
export default class extends Controller {
  static targets = ["inputs", "field", "sheet", "search", "list", "chip", "faces", "summary", "confirm",
                    "emptyTemplate", "oneTemplate", "chipTemplate", "addTemplate", "faceTemplate"]
  static values = {
    url: String, multiple: Boolean, source: String, productionId: String,
    exclude: Array, excludeLabel: String, required: Boolean, chosen: Array
  }

  connect() {
    this.chosen = new Map(this.chosenValue.map((person) => [String(person.id), person]))
    this.picked = new Map(this.chosen)
    this.ticket = 0
    this.keyHandler = (event) => { if (event.key === "Escape") this.cancel() }
    this.form = this.element.closest("form")
    if (this.form && this.requiredValue) {
      this.submitHandler = (event) => {
        if (this.chosen.size > 0) return
        event.preventDefault()
        event.stopImmediatePropagation()
        this.open()
      }
      this.form.addEventListener("submit", this.submitHandler, true)
    }
  }

  disconnect() {
    clearTimeout(this.timer)
    document.removeEventListener("keydown", this.keyHandler)
    if (this.submitHandler) this.form.removeEventListener("submit", this.submitHandler, true)
  }

  open(event) {
    event?.preventDefault()
    this.picked = new Map(this.chosen)
    this.searchTarget.value = ""
    this.sheetTarget.hidden = false
    document.addEventListener("keydown", this.keyHandler)
    this.updateFooter()
    this.fetchPage(1)
    // On a phone the keyboard would cover the list, so only a mouse
    // and keyboard start in the search box.
    if (window.matchMedia("(pointer: fine)").matches) requestAnimationFrame(() => this.searchTarget.focus())
  }

  cancel(event) {
    event?.preventDefault()
    this.close()
  }

  backdrop(event) {
    if (event.target === event.currentTarget) this.cancel()
  }

  close() {
    this.sheetTarget.hidden = true
    document.removeEventListener("keydown", this.keyHandler)
    clearTimeout(this.timer)
  }

  query() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.fetchPage(1), 250)
  }

  // Enter searches now; it never submits the form around the field.
  searchKey(event) {
    if (event.key !== "Enter") return
    event.preventDefault()
    clearTimeout(this.timer)
    this.fetchPage(1)
  }

  pickSource(event) {
    this.sourceValue = event.currentTarget.dataset.source
    this.chipTargets.forEach((chip) => chip.setAttribute("aria-pressed", String(chip === event.currentTarget)))
    this.fetchPage(1)
  }

  more(event) {
    event.preventDefault()
    const button = event.currentTarget
    button.disabled = true
    this.fetchPage(Number(button.dataset.page))
  }

  async fetchPage(page) {
    const params = new URLSearchParams({ from: this.sourceValue, q: this.searchTarget.value.trim(), page: String(page) })
    if (this.multipleValue) params.set("multiple", "1")
    if (this.productionIdValue) params.set("production_id", this.productionIdValue)
    if (this.excludeLabelValue) params.set("exclude_label", this.excludeLabelValue)
    this.excludeValue.forEach((id) => params.append("exclude[]", id))

    const ticket = ++this.ticket
    if (page === 1) this.listTarget.setAttribute("aria-busy", "true")
    let html
    try {
      const response = await fetch(`${this.urlValue}?${params}`, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" } })
      if (!response.ok) throw new Error(String(response.status))
      html = await response.text()
    } catch {
      html = page === 1 ? '<p class="px-4 py-10 text-center text-[15px] text-gray-500">We couldn\'t load the list. Close this and try again.</p>' : ""
    }
    if (ticket !== this.ticket) return

    if (page === 1) {
      this.listTarget.innerHTML = html
      this.listTarget.scrollTop = 0
      this.listTarget.removeAttribute("aria-busy")
    } else {
      this.listTarget.querySelector("[data-person-select-more]")?.remove()
      this.listTarget.insertAdjacentHTML("beforeend", html)
    }
    this.markRows()
  }

  toggle(event) {
    const person = JSON.parse(event.currentTarget.dataset.person)
    const id = String(person.id)
    if (!this.multipleValue) {
      this.picked = new Map([[id, person]])
    } else if (this.picked.has(id)) {
      this.picked.delete(id)
    } else {
      this.picked.set(id, person)
    }
    this.markRows()
    this.updateFooter()
  }

  confirm(event) {
    event?.preventDefault()
    if (this.picked.size === 0) return
    this.chosen = new Map(this.picked)
    this.close()
    this.renderField()
  }

  remove(event) {
    event.preventDefault()
    this.chosen.delete(String(event.currentTarget.dataset.id))
    this.renderField()
  }

  markRows() {
    this.listTarget.querySelectorAll("[data-person-select-row]").forEach((row) => {
      row.setAttribute("aria-checked", String(this.picked.has(row.dataset.personSelectRow)))
    })
  }

  updateFooter() {
    const people = [...this.picked.values()]
    const count = people.length
    let summary = "Nobody chosen yet"
    let label = this.multipleValue ? "Choose people" : "Choose"
    if (count === 1) {
      summary = `${people[0].name} chosen`
      label = `Choose ${people[0].name}`
    } else if (count > 1) {
      summary = `${count} people chosen`
      label = `Choose ${count} people`
    }
    this.summaryTarget.textContent = summary
    this.confirmTarget.disabled = count === 0
    const words = this.confirmTarget.querySelector("span") || this.confirmTarget
    words.textContent = label

    this.facesTarget.replaceChildren(...people.slice(0, 3).map((person) => this.fill(this.clone(this.faceTemplateTarget), person)))
  }

  // The hidden inputs the form sends, and the field showing who's chosen.
  renderField() {
    const people = [...this.chosen.values()]
    const name = this.inputsTarget.dataset.name
    const ids = people.length ? people.map((person) => String(person.id)) : [""]
    this.inputsTarget.replaceChildren(...ids.map((id) => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = name
      input.value = id
      return input
    }))

    if (people.length === 0) {
      this.fieldTarget.replaceChildren(this.clone(this.emptyTemplateTarget))
    } else if (!this.multipleValue) {
      this.fieldTarget.replaceChildren(this.fill(this.clone(this.oneTemplateTarget), people[0]))
    } else {
      const wrap = document.createElement("div")
      wrap.className = "flex flex-wrap items-center gap-2"
      people.forEach((person) => wrap.append(this.fill(this.clone(this.chipTemplateTarget), person)))
      wrap.append(this.clone(this.addTemplateTarget))
      this.fieldTarget.replaceChildren(wrap)
    }

    this.element.dispatchEvent(new CustomEvent("person-select:change", { bubbles: true, detail: { people } }))
    this.inputsTarget.firstElementChild?.dispatchEvent(new Event("change", { bubbles: true }))
  }

  clone(template) {
    return template.content.cloneNode(true)
  }

  // Fills a template's slots with a person.
  fill(fragment, person) {
    fragment.querySelectorAll('[data-slot="name"]').forEach((el) => { el.textContent = person.name })
    fragment.querySelectorAll('[data-slot="detail"]').forEach((el) => { el.textContent = person.detail || "" })
    fragment.querySelectorAll('[data-slot="initials"]').forEach((el) => {
      el.textContent = person.initials || ""
      el.hidden = Boolean(person.headshotUrl)
    })
    fragment.querySelectorAll('[data-slot="headshot"]').forEach((el) => {
      if (person.headshotUrl) el.src = person.headshotUrl
      el.hidden = !person.headshotUrl
    })
    fragment.querySelectorAll('[data-slot="remove"]').forEach((el) => {
      el.dataset.id = person.id
      el.setAttribute("aria-label", `Remove ${person.name}`)
    })
    return fragment
  }
}
