import { Controller } from "@hotwired/stimulus"

// The segment builder (manage/segments/_builder): a segment's rule as rows
// and groups. The rule is one tree, { match, conditions: [condition | group] },
// kept in a hidden JSON field that the server checks; this draws it from
// the choices the server gives (SegmentChoices), and keeps the numbers on
// the right in step with it (Manage::SegmentsController#count). While a
// count is on its way the last one is shown dimmed, and an answer to an
// older question is thrown away, so a number is never the wrong rule's.

const BOX = "px-2.5 py-2 bg-white border border-gray-300 rounded-lg shadow-sm text-sm text-gray-900 focus:outline-none focus:ring-2 focus:ring-pink-500 focus:border-pink-500"
const SELECT = `${BOX} max-w-full cursor-pointer`
// The light button (shared/button, secondary, xs) and its plus, for the two
// buttons drawn at the foot of every group.
const BUTTON = "inline-flex items-center justify-center gap-1.5 font-medium rounded transition-colors cursor-pointer whitespace-nowrap bg-white border border-gray-300 hover:bg-gray-50 text-gray-700 px-2 py-1 text-xs"
const PLUS = '<svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" stroke-width="1.5" stroke="currentColor" class="w-3 h-3" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" d="M12 4.5v15m7.5-7.5h-15"/></svg>'
const QUIET = "text-xs text-gray-500 hover:text-gray-800 cursor-pointer whitespace-nowrap"
const BADGE = "inline-flex items-center px-2 py-0.5 rounded-full bg-white border border-gray-200 text-xs font-semibold tabular-nums text-gray-700 transition-opacity"
const MAX_GROUP_DEPTH = 2

function addButton(text, path) {
    const button = el("button", BUTTON, { type: "button", "data-into": path })
    button.innerHTML = PLUS
    button.append(el("span", "", {}, text))
    return button
}

function el(tag, classes = "", attributes = {}, text = null) {
    const node = document.createElement(tag)
    if (classes) node.className = classes
    Object.entries(attributes).forEach(([name, value]) => { if (value !== null && value !== undefined) node.setAttribute(name, value) })
    if (text !== null) node.textContent = text
    return node
}

function number(value) {
    return Number(value || 0).toLocaleString("en-US")
}

function isGroup(node) {
    return node && !node.type && Array.isArray(node.conditions)
}

export default class extends Controller {
    static targets = ["form", "field", "match", "tree", "empty", "sentence", "count", "countWords", "countLine", "narrowBox", "narrowTitle",
        "narrow", "peopleBox", "people", "seeAll", "seeAllBox", "everyone", "everyoneTitle", "everyoneNote", "problem", "write"]
    static values = { rule: Object, choices: Object, countUrl: String, datesUrl: String, segmentId: Number, following: Number }

    connect() {
        this.rule = { match: this.ruleValue.match === "any" ? "any" : "all", conditions: Array.isArray(this.ruleValue.conditions) ? this.ruleValue.conditions : [] }
        this.choices = this.choicesValue
        // What each rule or group picks by itself, by the rule itself and
        // not by where it sits, so a count moves with its rule and is
        // dropped when the rule becomes a different one.
        this.known = new WeakMap()
        this.unfinished = []
        this.dates = {}
        this.request = 0
        this.matchTarget.value = this.rule.match
        this.render()
        this.refresh()
    }

    disconnect() {
        clearTimeout(this.timer)
        this.request += 1
    }

    // ---- the tree ----

    nodeAt(path) {
        if (path === "" || path === null || path === undefined) return this.rule
        return String(path).split(".").reduce((node, index) => node && node.conditions && node.conditions[Number(index)], this.rule)
    }

    parentOf(path) {
        const parts = String(path).split(".")
        const index = Number(parts.pop())
        return [this.nodeAt(parts.join(".")), index]
    }

    // UI-only notes on a condition (which production's dates are open) start
    // with an underscore and never reach the server.
    serialized() {
        return JSON.stringify(this.rule, (key, value) => (key.startsWith("_") ? undefined : value))
    }

    render() {
        this.treeTarget.replaceChildren(...this.rule.conditions.map((node, index) => this.nodeElement(node, String(index), 0, this.rule.conditions.length)))
        this.emptyTarget.classList.toggle("hidden", this.rule.conditions.length > 0)
        this.fieldTarget.value = this.serialized()
    }

    // redraw: the change adds, removes, or swaps boxes. A value typed into a
    // box that stays where it is must not redraw, or the box loses its place.
    // node: a rule whose boxes changed, so its last count is no longer its.
    changed({ redraw = false, node = null } = {}) {
        if (node) this.known.delete(node)
        if (redraw) this.render()
        else this.fieldTarget.value = this.serialized()
        this.dim()
        clearTimeout(this.timer)
        this.timer = setTimeout(() => this.refresh(), 300)
    }

    matchChanged() {
        this.rule.match = this.matchTarget.value === "any" ? "any" : "all"
        this.changed()
    }

    swallowEnter(event) {
        if (event.target.tagName !== "BUTTON") event.preventDefault()
    }

    addRule(event) {
        const path = event.currentTarget.dataset.into || ""
        const group = this.nodeAt(path)
        group.conditions.push(this.fresh("bought"))
        const added = [path, group.conditions.length - 1].filter(part => part !== "").join(".")
        this.changed({ redraw: true })
        // After this click has finished travelling, or the menu's own
        // outside-click handler would close it again.
        setTimeout(() => {
            const row = this.treeTarget.querySelector(`[data-path="${added}"]`)
            const opener = row && row.querySelector("[data-role='type']")
            if (opener) opener.click()
        }, 0)
    }

    addGroup(event) {
        const group = this.nodeAt(event.currentTarget.dataset.into || "")
        const parentMatch = group.match === "any" ? "any" : "all"
        group.conditions.push({ match: parentMatch === "all" ? "any" : "all", conditions: [this.fresh("bought")] })
        this.changed({ redraw: true })
    }

    remove(path) {
        const [parent, index] = this.parentOf(path)
        parent.conditions.splice(index, 1)
        this.changed({ redraw: true })
    }

    move(path, by) {
        const [parent, index] = this.parentOf(path)
        const to = index + by
        if (to < 0 || to >= parent.conditions.length) return
        const [node] = parent.conditions.splice(index, 1)
        parent.conditions.splice(to, 0, node)
        this.changed({ redraw: true })
    }

    setType(path, type) {
        const [parent, index] = this.parentOf(path)
        parent.conditions[index] = this.fresh(type)
        this.changed({ redraw: true })
    }

    // A new condition of a kind, with every box filled in where one can be.
    fresh(type) {
        const spec = this.choices.types[type]
        const node = { type }
        spec.parts.forEach(part => {
            if (part === "target") node.target = "any"
            if (part === "when") Object.assign(node, this.freshWhen(spec, type))
            if (part === "count") node.count = spec.count.default
            if (part === "dollars") node.dollars = spec.dollars.default
            if (part === "tier") node.tier = this.choices.tiers.length ? this.choices.tiers[0].value : ""
            if (part === "code") node.code = "any"
            if (part === "kind") node.kind = "checkout"
            if (part === "list") node.list_id = this.choices.lists.length ? this.choices.lists[0].value : null
            if (part === "email") node.email = "any"
            if (part === "link") node.link = "any"
            if (part === "who") node.who = "any"
            if (part === "segment") node.segment_id = this.choices.segments.length ? this.choices.segments[0].value : null
        })
        return node
    }

    freshWhen(spec, type) {
        if (spec.whens.includes("ever")) return { when: "ever" }
        const mode = spec.whenDefault || spec.whens[0]
        return { when: mode, amount: type === "last_bought" ? 90 : 30, unit: "days" }
    }

    // ---- drawing ----

    nodeElement(node, path, depth, siblings) {
        return isGroup(node) ? this.groupElement(node, path, depth, siblings) : this.ruleElement(node, path, depth, siblings)
    }

    groupElement(group, path, depth, siblings) {
        const box = el("div", "rounded-lg border border-pink-200 bg-pink-50 p-2.5 sm:p-3 space-y-2", { "data-path": path })
        const head = el("div", "flex flex-wrap items-center gap-2 text-sm font-semibold text-gray-900")
        const match = el("select", "px-2.5 py-1.5 bg-white border border-pink-300 rounded-lg text-sm font-semibold text-pink-700 focus:outline-none focus:ring-2 focus:ring-pink-500 focus:border-pink-500 cursor-pointer", { "aria-label": "All or any of this group" })
        ;["all", "any"].forEach(value => match.append(el("option", "", { value }, value)))
        match.value = group.match === "any" ? "any" : "all"
        match.addEventListener("change", () => { group.match = match.value; this.changed() })
        head.append(this.moveButtons(path, siblings), match, el("span", "", {}, "of these"), this.tail(group, path, "Remove the group"))
        box.append(head)
        group.conditions.forEach((child, index) => box.append(this.nodeElement(child, `${path}.${index}`, depth + 1, group.conditions.length)))
        const foot = el("div", "flex flex-wrap gap-x-5 gap-y-2 pt-1")
        const add = addButton("Add a rule to this group", path)
        add.addEventListener("click", event => this.addRule(event))
        foot.append(add)
        if (depth + 1 < MAX_GROUP_DEPTH) {
            const inner = addButton("Add a group inside", path)
            inner.addEventListener("click", event => this.addGroup(event))
            foot.append(inner)
        }
        box.append(foot)
        this.mark(box, path)
        return box
    }

    ruleElement(node, path, depth, siblings) {
        const spec = this.choices.types[node.type]
        const row = el("div", `rounded-lg border border-gray-200 ${depth > 0 ? "bg-white" : "bg-gray-50"} p-2.5 sm:p-3 flex flex-wrap items-center gap-2`, { "data-path": path })
        row.append(this.moveButtons(path, siblings), this.typeMenu(node, path))
        if (spec) spec.parts.forEach(part => row.append(...this.partElements(part, node, spec)))
        row.append(this.tail(node, path, "Remove"))
        this.mark(row, path)
        return row
    }

    mark(element, path) {
        if (this.unfinished.includes(path)) element.classList.add("ring-2", "ring-amber-400")
    }

    // The count of the people this part picks by itself, and its Remove.
    tail(node, path, removeWords) {
        const tail = el("span", "ml-auto flex items-center gap-3")
        const known = this.known.get(node)
        const badge = el("span", BADGE, { "data-count-path": path, title: "People this picks by itself" }, known === undefined ? "" : number(known))
        // By style: the class "hidden" loses to the badge's inline-flex.
        if (known === undefined) badge.style.display = "none"
        const remove = el("button", QUIET, { type: "button" }, removeWords)
        remove.addEventListener("click", () => this.remove(path))
        tail.append(badge, remove)
        return tail
    }

    moveButtons(path, siblings) {
        const wrap = el("span", "inline-flex flex-col -my-1")
        const index = Number(String(path).split(".").pop())
        ;[[-1, "Move up", "M5 15l7-7 7 7"], [1, "Move down", "M19 9l-7 7-7-7"]].forEach(([by, label, d]) => {
            const disabled = (by < 0 && index === 0) || (by > 0 && index === siblings - 1)
            const button = el("button", `p-0.5 rounded text-gray-400 ${disabled ? "opacity-30 cursor-default" : "hover:text-gray-700 hover:bg-gray-200 cursor-pointer"}`,
                { type: "button", title: label, "aria-label": label })
            if (disabled) button.disabled = true
            button.innerHTML = `<svg class="w-3.5 h-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2.5" d="${d}"/></svg>`
            button.addEventListener("click", () => this.move(path, by))
            wrap.append(button)
        })
        return wrap
    }

    // The first box of a rule: what it is about, from a grouped menu with a
    // search box.
    typeMenu(node, path) {
        const spec = this.choices.types[node.type]
        const wrap = el("div", "relative", { "data-controller": "dropdown" })
        const opener = el("button", `${BOX} font-medium inline-flex items-center gap-1.5 cursor-pointer`, { type: "button", "data-action": "click->dropdown#toggle", "data-role": "type", "aria-haspopup": "true" })
        opener.append(el("span", "", {}, spec ? spec.label : "Choose a rule"))
        opener.insertAdjacentHTML("beforeend", `<svg class="w-4 h-4 text-gray-400 flex-shrink-0" fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7"/></svg>`)
        const panel = el("div", "hidden absolute left-0 mt-1 w-[19rem] sm:w-[38rem] max-w-[90vw] max-h-[26rem] overflow-y-auto p-3 bg-white border border-gray-200 rounded-lg shadow-lg z-50", { "data-dropdown-target": "menu" })
        const search = el("input", `${BOX} w-full mb-3`, { type: "text", placeholder: "Find a rule", "aria-label": "Find a rule", autocomplete: "off" })
        const columns = el("div", "sm:columns-2 gap-6")
        const nothing = el("p", "hidden text-sm text-gray-500", {}, "No rule is about that.")
        this.choices.menu.forEach(group => {
            const section = el("div", "break-inside-avoid mb-3")
            section.append(el("div", "text-[11px] font-semibold text-gray-500 uppercase tracking-wide mb-1", {}, group.label))
            group.items.forEach(item => {
                const choice = el("button", `block w-full text-left px-2 py-1.5 rounded text-sm cursor-pointer hover:bg-pink-50 ${item.type === node.type ? "bg-pink-50" : ""}`, { type: "button", "data-words": `${item.label} ${item.hint} ${group.label}`.toLowerCase() })
                choice.append(el("span", "font-medium text-gray-900", {}, item.label), el("span", "text-gray-500", {}, ` ${item.hint}`))
                choice.addEventListener("click", () => this.setType(path, item.type))
                section.append(choice)
            })
            columns.append(section)
        })
        search.addEventListener("input", () => {
            const wanted = search.value.trim().toLowerCase()
            let shown = 0
            columns.querySelectorAll("[data-words]").forEach(choice => {
                const match = !wanted || choice.dataset.words.includes(wanted)
                choice.style.display = match ? "" : "none"
                if (match) shown += 1
            })
            columns.querySelectorAll(":scope > div").forEach(section => {
                section.style.display = Array.from(section.querySelectorAll("[data-words]")).some(choice => choice.style.display !== "none") ? "" : "none"
            })
            nothing.classList.toggle("hidden", shown > 0)
        })
        opener.addEventListener("click", () => setTimeout(() => { if (!panel.classList.contains("hidden")) search.focus() }, 0))
        panel.append(search, columns, nothing)
        wrap.append(opener, panel)
        return wrap
    }

    partElements(part, node, spec) {
        if (part.startsWith("words:")) return [el("span", "text-sm text-gray-700", {}, part.slice(6))]
        switch (part) {
            case "target": return this.targetElements(node, spec)
            case "when": return this.whenElements(node, spec)
            case "count": return [this.numberBox(node, "count", spec.count.min, "How many")]
            case "dollars": return [this.dollarsBox(node, spec)]
            case "tier": return [this.select(this.choices.tiers, node.tier, value => { node.tier = value; this.changed() }, { label: "Kind of ticket", placeholder: "Choose a kind of ticket" })]
            case "code": return [this.select([{ value: "any", label: "any code" }].concat(this.choices.codes), node.code, value => { node.code = value === "any" ? "any" : Number(value); this.changed() }, { label: "Discount code" })]
            case "kind": return [this.select(this.choices.kinds, node.kind, value => { node.kind = value; this.changed() }, { label: "How they joined" })]
            case "list": return [this.select(this.choices.lists, node.list_id, value => { node.list_id = Number(value); this.changed() }, { label: "Which list", placeholder: "Choose a list" })]
            case "email": return [this.select([{ value: "any", label: "any email" }].concat(this.choices.emails), node.email, value => { node.email = value === "any" ? "any" : Number(value); this.changed() }, { label: "Which email" })]
            case "link": return this.linkElements(node)
            case "who": return [this.select(this.choices.teams, node.who, value => { node.who = value; this.changed() }, { label: "Which of your people" })]
            case "segment": return [this.select(this.choices.segments, node.segment_id, value => { node.segment_id = Number(value); this.changed() }, { label: "Which segment", placeholder: "Choose a segment" })]
            default: return []
        }
    }

    // A select of { value, label }. A value that isn't among them (nothing
    // chosen yet, or something since removed) shows the placeholder.
    select(options, value, onChange, { label = null, placeholder = "Choose one" } = {}) {
        const select = el("select", SELECT, { "aria-label": label })
        const has = options.some(option => String(option.value) === String(value))
        if (!has) select.append(el("option", "", { value: "" }, placeholder))
        options.forEach(option => select.append(el("option", "", { value: option.value }, option.label)))
        select.value = has ? String(value) : ""
        select.addEventListener("change", () => { if (select.value !== "") onChange(select.value) })
        return select
    }

    numberBox(node, key, min, label) {
        const input = el("input", `${BOX} w-20 tabular-nums`, { type: "number", min, step: 1, inputmode: "numeric", "aria-label": label })
        input.value = node[key]
        input.addEventListener("input", () => {
            const value = parseInt(input.value, 10)
            if (Number.isFinite(value) && value >= min) { node[key] = value; this.changed() }
        })
        return input
    }

    dollarsBox(node, spec) {
        const wrap = el("span", "relative inline-flex items-center")
        wrap.append(el("span", "absolute left-2.5 text-sm text-gray-500 pointer-events-none", {}, "$"))
        const input = this.numberBox(node, "dollars", spec.dollars.min, "Dollars")
        input.className = `${BOX} w-28 pl-6 tabular-nums`
        wrap.append(input)
        return wrap
    }

    // What a rule about tickets is about: any show, a production, one date,
    // a kind of show, or a contractor's shows.
    targetElements(node, spec) {
        const [kind, id] = String(node.target || "any").split(":")
        const words = spec.coming ? this.choices.comingWords : (spec.courses ? this.choices.courseWords : this.choices.targetWords)
        let kinds = spec.targets.filter(option =>
            (option !== "genre" || this.choices.genres.length > 0 || kind === "genre") &&
            (option !== "contractor" || this.choices.contractors.length > 0 || kind === "contractor"))
        if (["list", "type"].includes(kind)) kinds = kinds.concat([kind])
        const options = kinds.map(option => ({ value: option, label: words[option] || this.choices.targetWords[option] }))
        const elements = [this.select(options, kind, value => {
            if (value === "genre") node.target = `genre:${this.choices.genres[0].value}`
            else if (value === "contractor") node.target = `contractor:${this.choices.contractors[0].value}`
            else node.target = value === "any" ? "any" : `${value}:`
            delete node._production_target
            this.changed({ redraw: true, node })
        }, { label: "Which shows" })]
        switch (kind) {
            case "production":
                elements.push(this.productionPicker(id, picked => { node.target = `production:${picked}`; this.changed({ redraw: true, node }) }, spec.courses ? "courses" : "shows"))
                break
            case "show":
                elements.push(...this.datePicker(node, "target", spec.coming))
                break
            case "genre":
                elements.push(this.select(this.choices.genres, id, value => { node.target = `genre:${value}`; this.changed() }, { label: "Kind of show" }))
                break
            case "contractor":
                elements.push(this.select(this.choices.contractors, id, value => { node.target = `contractor:${value}`; this.changed() }, { label: "Which contractor", placeholder: "Choose a contractor" }))
                break
            case "list":
                elements.push(this.select(this.choices.lists, id, value => { node.target = `list:${value}`; this.changed() }, { label: "Which list", placeholder: "Choose a list" }))
                break
            case "type":
                elements.push(this.select([{ value: "in_house", label: "in-house" }, { value: "third_party", label: "contract" }], id, value => { node.target = `type:${value}`; this.changed() }, { label: "Which type" }))
                break
        }
        return elements
    }

    linkElements(node) {
        const [kind] = String(node.link || "any").split(":")
        const elements = [this.select([{ value: "any", label: "any link" }, { value: "show", label: "the button for a date of" }], kind, value => {
            node.link = value === "show" ? "show:" : "any"
            delete node._production_link
            this.changed({ redraw: true, node })
        }, { label: "Which link" })]
        if (kind === "show") elements.push(...this.datePicker(node, "link", false))
        return elements
    }

    // One date: its production from the wide panel, then the date itself.
    // node[key] is "show:ID".
    datePicker(node, key, comingOnly) {
        const id = String(node[key] || "").split(":")[1] || ""
        const known = this.choices.shows[id]
        const note = `_production_${key}`
        const production = node[note] || (known && known.production) || null
        const elements = [this.productionPicker(production, picked => {
            node[note] = picked
            node[key] = "show:"
            this.changed({ redraw: true, node })
        }, "shows")]
        if (!production) return elements

        const select = el("select", SELECT, { "aria-label": "Which date" })
        select.append(el("option", "", { value: "" }, "Loading the dates"))
        select.disabled = true
        select.addEventListener("change", () => { node[key] = `show:${select.value}`; this.changed() })
        this.loadDates(production, comingOnly).then(dates => {
            select.replaceChildren(el("option", "", { value: "" }, dates.length ? "Choose a date" : (comingOnly ? "No dates are coming" : "No dates")))
            if (id && known && !dates.some(date => String(date.id) === id)) select.append(el("option", "", { value: id }, known.label))
            dates.forEach(date => {
                select.append(el("option", "", { value: date.id }, date.label))
                this.choices.shows[String(date.id)] = { label: date.label, production: Number(production) }
            })
            select.value = id
            select.disabled = false
        })
        elements.push(select)
        return elements
    }

    loadDates(production, comingOnly) {
        const key = `${production}:${comingOnly ? 1 : 0}`
        if (!this.dates[key]) {
            const url = `${this.datesUrlValue}?production_id=${encodeURIComponent(production)}${comingOnly ? "&coming=1" : ""}`
            this.dates[key] = fetch(url, { headers: { Accept: "application/json" } })
                .then(response => (response.ok ? response.json() : { dates: [] }))
                .then(data => data.dates || [])
                .catch(() => { delete this.dates[key]; return [] })
        }
        return this.dates[key]
    }

    // The wide production panel the filter bars use
    // (shared/filters/production_dropdown_filter): the same pink panel,
    // type chips (production-dropdown), and open and close (dropdown), with
    // a search box, and rows that pick instead of going to a page.
    productionPicker(current, onPick, which) {
        const all = this.choices.productions.filter(production => (which === "courses") === (production.type === "course"))
        const chosen = this.choices.productions.find(production => String(production.id) === String(current))
        const wrap = el("div", "relative", { "data-controller": "dropdown" })
        const opener = el("button", `${BOX} inline-flex items-center gap-1.5 max-w-full cursor-pointer`, { type: "button", "data-action": "click->dropdown#toggle", "aria-haspopup": "true" })
        opener.append(el("span", `truncate max-w-[14rem] ${chosen ? "" : "text-gray-500"}`, {}, chosen ? chosen.name : (which === "courses" ? "Choose a course" : "Choose a production")))
        opener.insertAdjacentHTML("beforeend", `<svg class="w-4 h-4 text-gray-400 flex-shrink-0" fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M19 9l-7 7-7-7"/></svg>`)
        const panel = el("div", "hidden absolute left-0 mt-1 w-[19rem] sm:w-[34rem] max-w-[90vw] p-2 bg-pink-500 rounded-lg shadow-lg z-50", { "data-dropdown-target": "menu", "data-controller": "production-dropdown" })
        const search = el("input", "w-full mb-2 px-3 py-1.5 rounded bg-white text-sm text-gray-900 placeholder-gray-400 focus:outline-none focus:ring-2 focus:ring-pink-200", { type: "text", placeholder: "Find a production", "aria-label": "Find a production", autocomplete: "off" })
        panel.append(search)
        const types = [...new Set(all.map(production => production.type))]
        if (types.length > 1) {
            const chips = el("div", "flex flex-wrap items-center gap-1.5 px-1 pb-2 border-b border-pink-400 mb-2")
            ;[["", "All types"]].concat(types.map(type => [type, this.choices.productionTypes[type] || type])).forEach(([type, label], index) => {
                chips.append(el("button", `px-2.5 py-1 rounded-full text-[11px] font-medium cursor-pointer transition hover:opacity-90 ${index === 0 ? "bg-white text-pink-600" : "bg-pink-600 text-white"}`,
                    { type: "button", "data-production-dropdown-target": "chip", "data-production-dropdown-type-param": type, "data-action": "click->production-dropdown#setType" }, label))
            })
            panel.append(chips)
        }
        const columns = el("div", "columns-1 sm:columns-2 lg:columns-3 gap-1 max-h-72 overflow-y-auto")
        all.forEach(production => {
            // The search hides the holder; the type chips hide the row inside it.
            const holder = el("div", "break-inside-avoid", { "data-name": production.name.toLowerCase() })
            const row = el("button", `block w-full text-left px-3 py-1.5 rounded text-xs font-medium text-white truncate transition hover:bg-pink-600 cursor-pointer ${chosen && chosen.id === production.id ? "bg-pink-600" : ""}`,
                { type: "button", title: production.name, "data-production-dropdown-target": "row", "data-type": production.type }, production.name)
            row.addEventListener("click", () => onPick(production.id))
            holder.append(row)
            columns.append(holder)
        })
        const none = el("div", "px-3 py-2 text-xs text-pink-100", { "data-production-dropdown-target": "empty", style: "display: none" }, "No productions of this type.")
        const unfound = el("div", "hidden px-3 py-2 text-xs text-pink-100", {}, all.length ? "No production has that in its name." : (which === "courses" ? "You have no courses." : "You have no productions."))
        if (!all.length) unfound.classList.remove("hidden")
        search.addEventListener("input", () => {
            const wanted = search.value.trim().toLowerCase()
            let shown = 0
            columns.querySelectorAll("[data-name]").forEach(holder => {
                const match = !wanted || holder.dataset.name.includes(wanted)
                holder.style.display = match ? "" : "none"
                if (match) shown += 1
            })
            if (all.length) unfound.classList.toggle("hidden", shown > 0)
        })
        opener.addEventListener("click", () => setTimeout(() => { if (!panel.classList.contains("hidden")) search.focus() }, 0))
        panel.append(columns, none, unfound)
        wrap.append(opener, panel)
        return wrap
    }

    // A stretch of time: at any time, in the last so many days, before or
    // on or after a date.
    whenElements(node, spec) {
        const options = spec.whens.map(mode => ({ value: mode, label: this.choices.whenWords[mode] }))
        const elements = [this.select(options, node.when, value => {
            node.when = value
            if (["within", "not_within"].includes(value)) {
                node.amount = node.amount || 30
                node.unit = node.unit || "days"
            }
            if (["before", "after"].includes(value) && !node.date) node.date = new Date().toISOString().slice(0, 10)
            this.changed({ redraw: true, node })
        }, { label: "When" })]
        if (["within", "not_within"].includes(node.when)) {
            elements.push(this.numberBox(node, "amount", 1, "How many"))
            elements.push(this.select(this.choices.units.map(unit => ({ value: unit, label: unit })), node.unit, value => { node.unit = value; this.changed() }, { label: "Days, weeks, months, or years" }))
        }
        if (["before", "after"].includes(node.when)) {
            const date = el("input", BOX, { type: "date", "aria-label": "Date" })
            date.value = node.date || ""
            date.addEventListener("change", () => { node.date = date.value; this.changed() })
            elements.push(date)
        }
        return elements
    }

    // ---- the numbers ----

    get token() {
        const meta = document.querySelector('meta[name="csrf-token"]')
        return meta ? meta.content : ""
    }

    // Everything that was counted for the rule as it was a moment ago.
    dim() {
        ;[this.countTarget, this.narrowTarget, this.peopleTarget, this.seeAllTarget].forEach(target => target.classList.add("opacity-40"))
        this.treeTarget.querySelectorAll("[data-count-path]").forEach(badge => badge.classList.add("opacity-40"))
    }

    ask(people) {
        return fetch(this.countUrlValue, {
            method: "POST",
            headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": this.token },
            body: JSON.stringify({ rule: this.serialized(), id: this.segmentIdValue || null, people })
        })
    }

    async refresh() {
        const request = ++this.request
        let data
        try {
            const response = await this.ask(4)
            if (request !== this.request) return
            if (!response.ok) return
            data = await response.json()
        } catch (error) {
            return
        }
        if (request !== this.request) return

        this.unfinished = data.unfinished || []
        this.treeTarget.querySelectorAll("[data-path]").forEach(row => {
            const marked = this.unfinished.includes(row.dataset.path)
            row.classList.toggle("ring-2", marked)
            row.classList.toggle("ring-amber-400", marked)
        })
        if (data.unfinished || data.loops) {
            // No count for a rule that isn't whole: the last number stays dimmed.
            this.countLineTarget.textContent = data.loops
                ? "A segment cannot contain itself. Take out the rule that names a segment built on this one."
                : "Choose something in each box of the rule marked in yellow to see the count."
            this.sentenceTarget.textContent = ""
            return
        }

        const parts = data.parts || {}
        Object.entries(parts).forEach(([path, count]) => { const node = this.nodeAt(path); if (node) this.known.set(node, count) })
        this.countTarget.textContent = number(data.total)
        ;[this.countTarget, this.narrowTarget, this.peopleTarget, this.seeAllTarget].forEach(target => target.classList.remove("opacity-40"))
        this.countWordsTarget.textContent = data.total === 1 ? "person matches right now" : "people match right now"
        this.countLineTarget.textContent = `of ${number(data.following)} following you · ${number(data.emailable)} can be emailed`
        this.treeTarget.querySelectorAll("[data-count-path]").forEach(badge => {
            const count = parts[badge.dataset.countPath]
            badge.textContent = count === undefined ? "" : number(count)
            badge.style.display = count === undefined ? "none" : ""
            badge.classList.remove("opacity-40")
        })
        const sentence = data.sentence || ""
        const everyone = !this.rule.conditions.length
        this.sentenceTarget.textContent = everyone ? "" : `In a sentence: ${sentence.charAt(0).toLowerCase()}${sentence.slice(1)}`
        this.drawSteps(data)
        this.drawPeople(data)
    }

    // "How the rules narrow it": what is left after each top-level rule in
    // turn. When any rule may match, the same bars add up instead.
    drawSteps(data) {
        const steps = data.steps || []
        this.narrowBoxTarget.classList.toggle("hidden", steps.length === 0)
        this.narrowTitleTarget.textContent = data.match === "any" ? "How the rules add up" : "How the rules narrow it"
        const whole = Math.max(data.following, 1)
        const rows = []
        if (data.match !== "any") rows.push(this.bar("Everyone", data.following, 1, "bg-gray-300"))
        steps.forEach(step => rows.push(this.bar(step.label, step.left, step.left / whole, "bg-pink-500")))
        this.narrowTarget.replaceChildren(...rows)
    }

    bar(label, count, share, color) {
        const row = el("div")
        const line = el("div", "flex items-baseline justify-between gap-3 text-sm text-gray-700")
        line.append(el("span", "min-w-0 line-clamp-2", { title: label }, label), el("span", "font-semibold tabular-nums text-gray-900", {}, number(count)))
        const track = el("div", "mt-1 h-2 rounded-full bg-gray-100 overflow-hidden")
        const fill = el("div", `h-2 rounded-full ${color}`)
        fill.style.width = `${count > 0 ? Math.max(share * 100, 1.5) : 0}%`
        track.append(fill)
        row.append(line, track)
        return row
    }

    drawPeople(data) {
        const people = data.people || []
        this.peopleBoxTarget.classList.toggle("hidden", people.length === 0)
        this.peopleTarget.replaceChildren(...people.map(person => this.person(person)))
        const more = data.total > people.length
        this.seeAllBoxTarget.classList.toggle("hidden", !more)
        this.seeAllTarget.textContent = `See all ${number(data.total)}`
    }

    person(person) {
        const row = el("div", "min-w-0 py-1")
        row.append(el("div", "font-semibold text-gray-900 truncate", {}, person.name), el("div", "text-xs text-gray-500", {}, person.line || ""))
        return row
    }

    // "See all": the first people the rule picks right now.
    async everyone() {
        this.everyoneTarget.replaceChildren(el("p", "py-2 text-gray-500", {}, "Loading the people who match"))
        this.everyoneNoteTarget.textContent = ""
        try {
            const response = await this.ask(200)
            const data = response.ok ? await response.json() : {}
            const people = data.people || []
            this.everyoneTitleTarget.textContent = data.total === 1 ? "1 person matches right now" : `${number(data.total || 0)} people match right now`
            this.everyoneTarget.replaceChildren(...people.map(person => this.person(person)))
            this.everyoneNoteTarget.textContent = (data.total || 0) > people.length
                ? `These are the first ${number(people.length)}. Save the segment to see everyone on its own page.`
                : "Save the segment to see what each person last came to on its own page."
        } catch (error) {
            this.everyoneTarget.replaceChildren(el("p", "py-2 text-gray-500", {}, "The people could not be loaded. Close this and try again."))
        }
    }

    // ---- saving ----

    // "Save and write to them": save here, then hand the segment to the
    // route that makes a draft email, which opens the draft.
    async saveAndWrite(event) {
        event.preventDefault()
        if (!this.formTarget.reportValidity()) return
        this.fieldTarget.value = this.serialized()
        this.problemTarget.classList.add("hidden")
        this.writeTarget.disabled = true
        let data = {}
        let ok = false
        try {
            const response = await fetch(this.formTarget.action, { method: "POST", headers: { Accept: "application/json", "X-CSRF-Token": this.token }, body: new FormData(this.formTarget) })
            ok = response.ok
            data = await response.json()
        } catch (error) {
            ok = false
        }
        if (!ok || !data.write_url) {
            this.problemTarget.textContent = (data.errors && data.errors.length ? data.errors : ["The segment could not be saved. Try again."]).join(" ")
            this.problemTarget.classList.remove("hidden")
            this.writeTarget.disabled = false
            return
        }
        const form = el("form", "hidden", { method: "post", action: data.write_url })
        form.append(el("input", "", { type: "hidden", name: "authenticity_token", value: this.token }), el("input", "", { type: "hidden", name: "segment_id", value: data.segment_id }))
        document.body.append(form)
        form.requestSubmit()
    }
}
