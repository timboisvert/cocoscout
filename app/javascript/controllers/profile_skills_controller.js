import { Controller } from "@hotwired/stimulus"

// Skills in the profile editor: the performer's own, as chips in their own
// order, over the whole list by category.
//
// Every change is sent with the section's form, and the server draws the
// section again. What is not the server's to keep (the category being
// looked at, what was typed in Find a skill, which chip the keyboard was
// on) is kept here across that redraw.
//
// Things are hidden with the hidden attribute, never the "hidden" class:
// a chip is inline-flex, and that class loses to it.
const CATEGORY = "selectedSkillCategory"
const FOUND = "skillSearch"
const MOVED = "skillMoved"

export default class extends Controller {
    static targets = ["categoryButton", "categoryPanel", "categories", "search", "none", "own", "ownError", "mine"]
    static values = { scope: { type: String, default: "person" } }

    connect() {
        const category = this.kept(CATEGORY)
        if (category) this.showCategory(category)
        const found = this.kept(FOUND)
        if (found && this.hasSearchTarget) {
            this.searchTarget.value = found
            this.find()
        }
        this.setUpDragging()
        this.refocusMovedChip()
    }

    get form() {
        return this.element.closest("form")
    }

    // ---- the list

    selectCategory(event) {
        if (this.hasSearchTarget && this.searchTarget.value !== "") {
            this.searchTarget.value = ""
            this.keep(FOUND, "")
        }
        this.showCategory(event.currentTarget.dataset.category)
        this.find()
    }

    showCategory(category) {
        if (!this.categoryPanelTargets.some(panel => panel.dataset.category === category)) return
        this.keep(CATEGORY, category)
        this.category = category
        this.categoryButtonTargets.forEach(button => {
            const chosen = button.dataset.category === category
            button.classList.toggle("bg-pink-50", chosen)
            button.classList.toggle("text-pink-700", chosen)
            button.classList.toggle("text-gray-700", !chosen)
            button.classList.toggle("hover:bg-gray-50", !chosen)
            button.setAttribute("aria-pressed", chosen)
        })
        this.categoryPanelTargets.forEach(panel => { panel.hidden = panel.dataset.category !== category })
    }

    // Typing looks through every category at once; with nothing typed, the chosen category shows.
    find() {
        const wanted = this.hasSearchTarget ? this.searchTarget.value.trim().toLowerCase() : ""
        this.keep(FOUND, wanted ? this.searchTarget.value : "")
        const category = this.category || this.categoryPanelTargets[0]?.dataset.category
        let matches = 0
        this.categoryPanelTargets.forEach(panel => {
            let here = 0
            panel.querySelectorAll("[data-listed-skill]").forEach(skill => {
                const match = !wanted || skill.dataset.name.toLowerCase().includes(wanted)
                skill.hidden = !match
                if (match) here += 1
            })
            panel.hidden = wanted ? here === 0 : panel.dataset.category !== category
            if (wanted) matches += here
        })
        if (this.hasCategoriesTarget) this.categoriesTarget.hidden = !!wanted
        if (this.hasNoneTarget) this.noneTarget.hidden = !wanted || matches > 0
        // Nothing on the list: what was typed is ready to be added as their own.
        // Once the search is cleared or finds something, those words leave the window again, unless they were changed there.
        if (!this.hasOwnTarget) return
        if (wanted && matches === 0) {
            this.offered = this.searchTarget.value.trim()
            this.ownTarget.value = this.offered
        } else if (this.offered !== undefined) {
            if (this.ownTarget.value === this.offered) this.ownTarget.value = ""
            this.offered = undefined
        }
    }

    // Enter in Find a skill does nothing: there is nothing to send.
    stay(event) {
        event.preventDefault()
    }

    // A tap on a listed skill adds it, or takes it off.
    toggle(event) {
        const skill = event.currentTarget
        if (skill.dataset.skillId) {
            const chip = this.chips.find(mine => mine.dataset.skillId === skill.dataset.skillId)
            if (chip) return this.takeOff(chip)
        }
        this.send(skill.dataset.category, skill.dataset.name)
    }

    // "Add your own skill" opened its window: the keyboard goes to the
    // field, which already holds what was looked for and not found.
    ownOpened() {
        if (this.hasOwnErrorTarget) this.ownErrorTarget.hidden = true
        setTimeout(() => {
            this.ownTarget.focus()
            this.ownTarget.select()
        }, 50)
    }

    addOwn(event) {
        event.preventDefault()
        const name = this.ownTarget.value.trim()
        if (!name) {
            if (this.hasOwnErrorTarget) this.ownErrorTarget.hidden = false
            return this.ownTarget.focus()
        }
        this.keep(FOUND, "")
        this.send("your_own", name)
    }

    // ---- their own

    get chips() {
        return this.hasMineTarget ? Array.from(this.mineTarget.querySelectorAll(":scope > [data-skill-chip]")) : []
    }

    // The same test the chips' classes make (sm:pointer-fine): a mouse on a screen wider than a phone.
    get mouse() {
        return window.matchMedia("(min-width: 640px) and (pointer: fine)").matches
    }

    // With a mouse a chip is dragged and has its own X. Touched, or chosen with the keyboard, it opens the one menu.
    chipPressed(event) {
        if (event.type === "click" && this.mouse) return
        // A key pressed on the chip's own X is the X's.
        if (event.type !== "click" && event.target !== event.currentTarget) return
        const chip = event.currentTarget
        const sheet = this.sheet
        if (!sheet) return
        this.current = chip
        sheet.querySelector("h3").textContent = chip.dataset.skillName
        const chips = this.chips
        sheet.querySelectorAll("[data-act]").forEach(item => {
            const first = chips[0] === chip, last = chips[chips.length - 1] === chip
            item.hidden = (first && (item.dataset.act === "front" || item.dataset.act === "earlier")) || (last && item.dataset.act === "later")
        })
        sheet.classList.remove("hidden")
    }

    get sheet() {
        return this.element.querySelector("#skill-actions")
    }

    // An item of that menu. The menu has already closed itself (menu-item).
    act(event) {
        const chip = this.current
        if (!chip) return
        const act = event.currentTarget.dataset.act
        if (act === "remove") return this.takeOff(chip)
        if (act === "front") return this.place(chip, this.chips[0])
        this.step(chip, act === "earlier" ? -1 : 1)
    }

    remove(event) {
        this.takeOff(event.currentTarget.closest("[data-skill-chip]"))
    }

    earlier(event) {
        this.step(event.currentTarget, -1, true)
    }

    later(event) {
        this.step(event.currentTarget, 1, true)
    }

    step(chip, by, keyboard = false) {
        const chips = this.chips
        const at = chips.indexOf(chip)
        const to = at + by
        if (to < 0 || to >= chips.length) return
        this.place(chip, by < 0 ? chips[to] : chips[to].nextElementSibling, keyboard)
    }

    // Puts a chip before another (or last), numbers them all, and saves.
    place(chip, before, keyboard = false) {
        this.mineTarget.insertBefore(chip, before || null)
        if (keyboard) this.keep(MOVED, JSON.stringify({ id: chip.dataset.skillId, at: Date.now() }))
        this.saveOrder()
    }

    saveOrder() {
        this.chips.forEach((chip, index) => {
            const position = chip.querySelector("input[name$='[position]']")
            if (position) position.value = index
        })
        this.form.requestSubmit()
    }

    takeOff(chip) {
        chip.querySelector(".destroy-field").value = "1"
        chip.hidden = true
        this.form.requestSubmit()
    }

    // A new skill: two fields the form sends once.
    send(category, name) {
        const key = Date.now()
        const add = (field, value) => {
            const input = document.createElement("input")
            input.type = "hidden"
            input.name = `${this.scopeValue}[profile_skills_attributes][${key}][${field}]`
            input.value = value
            input.dataset.newSkill = ""
            this.form.appendChild(input)
        }
        add("category", category)
        add("skill_name", name)
        // If the save is refused the list is not drawn again: the fields must not be sent a second time.
        this.form.addEventListener("turbo:submit-end", () => this.form.querySelectorAll("[data-new-skill]").forEach(input => input.remove()), { once: true })
        this.form.requestSubmit()
    }

    // Dragging, with a mouse: the chip follows the pointer among the others, and the new order is saved when it is let go.
    setUpDragging() {
        this.chips.forEach(chip => {
            chip.addEventListener("dragstart", event => {
                if (!this.mouse) return event.preventDefault()
                this.dragged = chip
                this.orderBefore = this.chips.map(each => each.dataset.skillId).join(",")
                event.dataTransfer.effectAllowed = "move"
                event.dataTransfer.setData("text/plain", chip.dataset.skillName)
                setTimeout(() => chip.classList.add("opacity-40"), 0)
            })
            chip.addEventListener("dragover", event => {
                if (!this.dragged || this.dragged === chip) return
                event.preventDefault()
                const box = chip.getBoundingClientRect()
                const before = event.clientX < box.left + box.width / 2
                this.mineTarget.insertBefore(this.dragged, before ? chip : chip.nextElementSibling)
            })
            chip.addEventListener("drop", event => event.preventDefault())
            chip.addEventListener("dragend", () => {
                chip.classList.remove("opacity-40")
                this.dragged = null
                if (this.chips.map(each => each.dataset.skillId).join(",") !== this.orderBefore) this.saveOrder()
            })
        })
    }

    // A chip moved with the arrow keys keeps the keyboard after the list is drawn again.
    refocusMovedChip() {
        let moved
        try { moved = JSON.parse(this.kept(MOVED) || "null") } catch { return }
        if (!moved) return
        this.keep(MOVED, "")
        if (Date.now() - moved.at > 10000) return
        const chip = this.chips.find(each => each.dataset.skillId === moved.id)
        if (chip) chip.focus({ preventScroll: true })
    }

    // A browser that refuses sessionStorage only loses these niceties.
    kept(key) {
        try { return sessionStorage.getItem(key) } catch { return null }
    }

    keep(key, value) {
        try { value ? sessionStorage.setItem(key, value) : sessionStorage.removeItem(key) } catch { /* nothing kept */ }
    }
}
