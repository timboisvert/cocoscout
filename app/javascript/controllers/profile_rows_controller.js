import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// A list in the profile editor whose rows are changed where they sit:
// credits (and their sections), and training.
//
// Every field is the form's own, drawn by the server (shared/profiles/
// row_panel): the pencil opens a row's fields, Save sends the form, and
// Cancel puts the fields back as they were drawn. Nothing is built here.
//
// The fields that add a new row carry data-name, not name, until Add is
// pressed: a save of anything else in the form (a drag, a rename) never
// adds a half-typed row.
const ADDED = "profile-rows-added"

export default class extends Controller {
    static values = { name: String }

    connect() {
        this.afterAdd()
    }

    get form() {
        return this.element.querySelector("form") || this.element.closest("form")
    }

    // The pencil, and the menu's Edit: open this row's fields.
    edit(event) {
        const row = event.currentTarget.closest("[data-row]")
        const panel = this.panelOf(row)
        if (!panel) return
        this.closeOpenRows()
        panel.hidden = false
        this.sync(panel)
        this.focusFirst(panel)
    }

    save(event) {
        this.saveFrom(event.currentTarget.closest("[data-row-panel]"))
    }

    cancel(event) {
        this.close(event.currentTarget.closest("[data-row-panel]"))
    }

    // A press on the dimmed page behind a phone's sheet. From sm up the panel is a box in the page with nothing behind it.
    backdrop(event) {
        if (event.target !== event.currentTarget) return
        if (!window.matchMedia("(max-width: 639px)").matches) return
        this.close(event.currentTarget)
    }

    // Enter accepts the fields it is pressed in; Escape closes them.
    key(event) {
        const scope = event.currentTarget
        if (event.key === "Escape" && scope.hasAttribute("data-row-panel")) {
            event.preventDefault()
            this.close(scope)
            return
        }
        if (event.key !== "Enter" || event.isComposing) return
        if (event.target.tagName === "TEXTAREA" || event.target.tagName === "BUTTON") return
        event.preventDefault()
        event.stopPropagation()
        if (scope.hasAttribute("data-add-panel") || scope.hasAttribute("data-add-fields")) {
            this.addFrom(scope.hasAttribute("data-add-fields") ? scope : scope.querySelector("[data-add-fields]"), true)
        } else {
            this.saveFrom(scope)
        }
    }

    // A phone's "Add a credit": the same fields, as a sheet.
    openAdd() {
        const panel = this.addPanel
        if (!panel) return
        this.closeOpenRows()
        panel.classList.remove("max-sm:hidden")
        this.focusFirst(panel)
    }

    // "Add a credit to Improv": the fields at the top, with that section chosen.
    addTo(event) {
        const panel = this.addPanel
        if (!panel) return
        const select = panel.querySelector("[data-section-select]")
        if (select) select.value = event.currentTarget.dataset.section
        this.sync(panel)
        this.openAdd()
        panel.scrollIntoView({ block: "center", behavior: "smooth" })
    }

    add(event) {
        const button = event.currentTarget
        const panel = button.closest("[data-row-panel]")
        const fields = panel ? panel.querySelector("[data-add-fields]") : button.closest("[data-add-fields]")
        if (button.dataset.fill) fields.querySelector("[data-first-field]").value = button.dataset.fill
        this.addFrom(fields, button.dataset.again === "true")
    }

    addFrom(fields, again) {
        if (!fields || !this.valid(fields)) return
        const sent = Array.from(fields.querySelectorAll("[data-name]")).filter(field => !field.closest("[hidden]") && !field.disabled)
        sent.forEach(field => { field.name = field.dataset.name })
        const panel = fields.closest("[data-add-panel]")
        if (panel) this.remember(panel, again)
        // The redraw gives the keyboard back to the field of the same id that
        // had it: the first one, for the next row.
        if (panel && again) fields.querySelector("[data-first-field]")?.focus()
        // Whatever comes back, the fields go back to having no name.
        this.form.addEventListener("turbo:submit-end", () => sent.forEach(field => field.removeAttribute("name")), { once: true })
        this.form.requestSubmit()
    }

    // The X, and the menu's Remove. The pressed button is read before the
    // question: once the script has waited for an answer, the event no
    // longer says what was pressed.
    async remove(event) {
        const button = event.currentTarget
        const row = button.closest("[data-row]")
        const title = button.dataset.removeTitle
        const message = button.dataset.removeMessage
        if (!(await confirmDialog({ title, message, confirmText: "Remove" }))) return

        const gone = Array.from(row.querySelectorAll(".destroy-field")).find(field => field.closest("[data-row]") === row)
        if (!gone) return
        gone.value = "1"
        row.hidden = true
        this.form.requestSubmit()
    }

    toggleOngoing(event) {
        this.sync(event.currentTarget.closest("[data-row-panel]"))
    }

    sectionChosen(event) {
        const panel = event.currentTarget.closest("[data-row-panel]")
        this.sync(panel)
        if (event.currentTarget.value === "new") panel.querySelector("[data-new-section] input")?.focus()
    }

    // ---- the rest is how the above is done

    get addPanel() {
        return this.element.querySelector("[data-add-panel]")
    }

    // A section's row holds its credits' rows: a row's panel is the one that belongs to it, not to a row inside it.
    panelOf(row) {
        if (!row) return null
        return Array.from(row.querySelectorAll("[data-row-panel]")).find(panel => panel.closest("[data-row]") === row)
    }

    saveFrom(panel) {
        if (!panel || !this.valid(panel)) return
        this.form.requestSubmit()
    }

    close(panel) {
        if (!panel) return
        this.reset(panel)
        if (panel.hasAttribute("data-add-panel")) {
            panel.classList.add("max-sm:hidden")
        } else {
            panel.hidden = true
            // The keyboard goes back to the pencil that opened the fields, where there is one to see.
            const row = panel.closest("[data-row]")
            const pencil = row && Array.from(row.querySelectorAll("[data-row-pencil] button")).find(button => button.closest("[data-row]") === row)
            if (pencil && pencil.offsetParent) pencil.focus({ preventScroll: true })
        }
    }

    closeOpenRows() {
        this.element.querySelectorAll("[data-row-panel]:not([hidden]):not([data-add-panel])").forEach(panel => {
            this.reset(panel)
            panel.hidden = true
        })
    }

    // Back to what the server drew.
    reset(panel) {
        panel.querySelectorAll("input, select, textarea").forEach(field => {
            if (field.type === "hidden") return
            if (field.type === "checkbox") {
                field.checked = field.defaultChecked
            } else if (field.tagName === "SELECT") {
                Array.from(field.options).forEach(option => { option.selected = option.defaultSelected })
                if (field.selectedIndex < 0) field.selectedIndex = 0
            } else {
                field.value = field.defaultValue
            }
            this.say(field, null)
        })
        this.sync(panel)
    }

    // What the fields show follows what is chosen: no end year while it is
    // still running, and a name for a new section only when one is asked for.
    sync(panel) {
        if (!panel) return
        const ongoing = panel.querySelector("[data-ongoing]")
        const yearEnd = panel.querySelector("[data-year-end]")
        if (ongoing && yearEnd) {
            yearEnd.disabled = ongoing.checked
            if (ongoing.checked) {
                yearEnd.value = ""
                this.say(yearEnd, null)
            }
        }
        const select = panel.querySelector("[data-section-select]")
        const fresh = panel.querySelector("[data-new-section]")
        if (select && fresh) fresh.hidden = select.value !== "new"
    }

    // Says what is missing under the field it is missing from, and puts the keyboard on the first one.
    valid(scope) {
        let first = null
        scope.querySelectorAll("[data-required], [data-invalid]").forEach(field => {
            let message = null
            if (!field.disabled && !field.closest("[hidden]")) {
                if (field.dataset.required && field.value.trim() === "") message = field.dataset.required
                else if (!field.checkValidity()) message = field.dataset.invalid || field.dataset.required
            }
            this.say(field, message)
            if (message && !first) first = field
        })
        if (first) first.focus()
        return !first
    }

    say(field, message) {
        let line = field.parentElement.querySelector(":scope > [data-field-error]")
        if (!message) {
            if (line) line.remove()
            field.removeAttribute("aria-invalid")
            return
        }
        if (!line) {
            line = document.createElement("p")
            line.dataset.fieldError = ""
            line.className = "mt-1 text-sm text-red-600"
            field.insertAdjacentElement("afterend", line)
        }
        line.textContent = message
        field.setAttribute("aria-invalid", "true")
    }

    focusFirst(panel) {
        const first = panel.querySelector("[data-first-field]") || panel.querySelector("input:not([type=hidden]):not([disabled]), select, textarea")
        if (!first) return
        first.focus()
        if (first.select && first.type !== "number") first.select()
    }

    // A row was added and the list was drawn again: the keyboard goes back
    // to the first field for the next one, with the year and the section it
    // was just given.
    remember(panel, again) {
        const select = panel.querySelector("[data-keep='section']")
        let section = ""
        if (select) {
            section = select.value === "new"
                ? (panel.querySelector("[data-new-section] input")?.value || "").trim()
                : (select.value === "" ? "" : select.options[select.selectedIndex].text)
        }
        const year = panel.querySelector("[data-keep='year']")?.value || ""
        try {
            sessionStorage.setItem(ADDED, JSON.stringify({ name: this.nameValue, again, year, section, at: Date.now() }))
        } catch { /* no storage: the row is still added */ }
    }

    afterAdd() {
        let added
        try { added = JSON.parse(sessionStorage.getItem(ADDED) || "null") } catch { return }
        if (!added || added.name !== this.nameValue) return
        try { sessionStorage.removeItem(ADDED) } catch { /* nothing to clear */ }
        if (Date.now() - added.at > 5000 || !added.again) return

        const panel = this.addPanel
        if (!panel) return
        const year = panel.querySelector("[data-keep='year']")
        if (year && added.year) year.value = added.year
        const select = panel.querySelector("[data-keep='section']")
        if (select && added.section) {
            const match = Array.from(select.options).find(option => option.value !== "new" && option.text.trim().toLowerCase() === added.section.toLowerCase())
            if (match) select.value = match.value
        }
        this.sync(panel)
        panel.classList.remove("max-sm:hidden")
        this.focusFirst(panel)
    }
}
