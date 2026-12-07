import { Controller } from "@hotwired/stimulus"

// Writing an email on the email itself (the Newsletters redesign, Design A).
//
// The email in the middle is a frame the server draws with the real mailer
// (FollowerMailer#canvas): the same layout and block templates a reader
// gets, each block in a wrapper that names it. This controller keeps the
// list of blocks, dresses the frame so a block can be selected, moved,
// duplicated, removed, and typed into, fills the panel on the right from
// the selected block, and saves every change a moment later. Each save
// answers with the email drawn again, and only the blocks that changed are
// swapped in, so nothing here ever draws a block itself.
//
// Below the xl width the frame is hidden and the email is the list of its
// blocks; a block opens in a sheet (the same panel), and the preview is
// behind its button.
//
// "Saved" is shown only when nothing is waiting and the last save worked.
const CHROME = `
  [data-block] { position: relative; cursor: pointer; }
  [data-block]::after { content: ""; position: absolute; inset: 2px 12px; border: 2px solid transparent; border-radius: 10px; pointer-events: none; }
  [data-block]:hover::after { border-color: #fbcfe8; }
  [data-block].cs-selected::after { border-color: #ec4899; }
  [data-cs-field] { cursor: text; outline: none; }
  [data-cs-field]:empty::before { content: attr(data-placeholder); color: #9ca3af; }
  .words[data-cs-field] { min-height: 24px; }
  .words[data-cs-field] p { margin: 0 0 12px; }
  .cs-bar { position: absolute; top: -11px; right: 22px; z-index: 5; display: flex; align-items: center; gap: 2px; padding: 2px 4px 2px 10px;
    background: #ec4899; color: #fff; border-radius: 999px; font: 600 11px/1.2 -apple-system, "Segoe UI", Arial, sans-serif; white-space: nowrap; cursor: default; }
  .cs-bar button { all: unset; cursor: pointer; padding: 3px 6px; border-radius: 999px; color: #fff; font: inherit; }
  .cs-bar button:hover, .cs-bar button:focus-visible { background: rgba(255, 255, 255, .25); }
  .cs-bar button[disabled] { opacity: .45; cursor: default; }
  .cs-plus { position: relative; height: 0; z-index: 4; }
  .cs-plus > span { position: absolute; left: 24px; right: 24px; top: -10px; height: 20px; display: flex; align-items: center; gap: 6px; cursor: pointer; opacity: 0; transition: opacity .12s; }
  .cs-plus > span i { flex: 1; border-top: 1.5px dashed #f472b6; }
  .cs-plus > span b { width: 18px; height: 18px; border-radius: 999px; background: #ec4899; color: #fff; font: 700 14px/18px Arial, sans-serif; text-align: center; }
  .cs-plus:hover > span, .cs-plus.cs-near > span, .cs-plus.cs-here > span, .cs-dragging .cs-plus > span { opacity: 1; }
  .cs-dragging .cs-plus > span { opacity: .45; }
  .cs-dragging .cs-plus.cs-here > span { opacity: 1; }
  .cs-plus.cs-here > span i { border-top-style: solid; border-top-width: 2px; }
  .cs-plus.cs-last { height: 26px; }
  .cs-plus.cs-last > span { top: 3px; opacity: .55; }
  .cs-empty { padding: 34px 28px 10px; text-align: center; color: #6b7280; font-size: 14px; }
  .cs-adding { padding: 18px 28px; color: #9ca3af; font-size: 13px; text-align: center; }
  a { cursor: inherit; }
`

const ON = ["bg-pink-500", "text-white"]
const OFF = ["bg-gray-100", "text-gray-700", "hover:bg-gray-200"]

export default class extends Controller {
    static targets = ["frame", "status", "subject", "preheader", "name", "panels", "panel", "settings", "inspector", "inspectorTitle", "backdrop",
        "list", "undo", "undoWords", "adder", "fillMenu", "fillMissing", "blockActions"]
    // `nothing` is what the panel is called with no block selected, and
    // `defaults` what a block of each kind starts with, on top of its own:
    // a template in the builder gives both (NewsletterTemplateBuilder).
    static values = { saveUrl: String, imageUrl: String, blocks: Array, labels: Object, images: Object,
                      nothing: { type: String, default: "This email" }, defaults: { type: Object, default: {} } }

    connect() {
        this.blocks = JSON.parse(JSON.stringify(this.blocksValue || [])).map(block => this.withDefaults(block))
        this.images = { ...(this.imagesValue || {}) }
        this.selected = null
        this.insertAt = null
        this.timer = null
        this.saving = false
        this.again = false
        this.failed = false
        this.locked = false
        this.rev = 0
        this.savedRev = 0
        this.raw = new Map()
        this.lastField = null
        this.removed = null
        this.onLeave = this.flush.bind(this)
        this.onVisit = this.beforeVisit.bind(this)
        this.onSelection = this.parentSelection.bind(this)
        this.onResize = () => this.fit()
        window.addEventListener("beforeunload", this.onLeave)
        window.addEventListener("resize", this.onResize)
        document.addEventListener("click", this.onVisit, true)
        document.addEventListener("selectionchange", this.onSelection)
        if (this.hasFrameTarget) {
            this.onFrameLoad = () => this.frameReady()
            this.frameTarget.addEventListener("load", this.onFrameLoad)
            // The email is ready to write on as soon as its words are there,
            // without waiting for every picture in it.
            let tries = 0
            this.waiting = setInterval(() => {
                tries += 1
                const doc = this.frameDocument()
                if (doc && doc.readyState !== "loading" && doc.querySelector("[data-canvas-blocks]")) { clearInterval(this.waiting); this.frameReady() }
                else if (tries > 400) clearInterval(this.waiting)
            }, 50)
        }
        this.fit()
        this.renderList()
        this.fillInspector()
        this.status()
    }

    disconnect() {
        window.removeEventListener("beforeunload", this.onLeave)
        window.removeEventListener("resize", this.onResize)
        document.removeEventListener("click", this.onVisit, true)
        this.flush()
        document.removeEventListener("selectionchange", this.onSelection)
        if (this.hasFrameTarget && this.onFrameLoad) this.frameTarget.removeEventListener("load", this.onFrameLoad)
        this.observer?.disconnect()
        clearInterval(this.waiting)
        clearTimeout(this.timer)
        clearTimeout(this.retry)
    }

    // --- the shape of the page ---

    wide() {
        return window.matchMedia("(min-width: 1280px)").matches
    }

    // From xl up the editor fills what is left of the window, and its three
    // columns scroll on their own.
    fit() {
        if (!this.wide()) { this.element.style.height = ""; return }
        const top = this.element.getBoundingClientRect().top + window.scrollY
        this.element.style.height = `${Math.max(420, window.innerHeight - top)}px`
    }

    // --- saving ---

    pending() {
        return !!this.timer || this.saving || this.failed || this.rev !== this.savedRev
    }

    changed(wait = 500) {
        this.rev += 1
        this.renderList()
        if (this.locked) return
        clearTimeout(this.timer)
        clearTimeout(this.retry)
        this.timer = setTimeout(() => this.save(), wait)
        this.status()
    }

    // The subject and the preview line.
    typed() {
        if (this.hasNameTarget) this.nameTarget.textContent = this.subjectTarget.value.trim() || "New email"
        this.changed(800)
    }

    payload() {
        const blocks = {}
        this.blocks.forEach(block => {
            const { id, ...fields } = block
            blocks[id] = fields
        })
        return {
            follower_email: { subject: this.subjectTarget.value, preheader: this.preheaderTarget.value },
            blocks,
            block_order: this.blocks.map(block => block.id)
        }
    }

    save() {
        clearTimeout(this.timer)
        clearTimeout(this.retry)
        this.timer = null
        if (this.saving) { this.again = true; return this.running }
        this.saving = true
        this.status()
        const rev = this.rev
        this.running = (async () => {
            try {
                const response = await fetch(this.saveUrlValue, {
                    method: "PATCH",
                    headers: { "Accept": "application/json", "Content-Type": "application/json", "X-CSRF-Token": this.token() },
                    body: JSON.stringify(this.payload()),
                    credentials: "same-origin"
                })
                const answer = await response.json().catch(() => ({}))
                if (response.status === 409) { this.locked = true; this.lockedWords = answer.error || "This email can't be changed now." }
                if (!response.ok || !answer.saved) throw new Error(answer.error || "")
                this.failed = false
                this.savedRev = rev
                this.adopt(answer, rev)
            } catch (_error) {
                this.failed = true
                if (!this.locked) this.retry = setTimeout(() => this.save(), 5000)
            } finally {
                this.saving = false
            }
            if (this.again) { this.again = false; await this.save() }
            this.status()
        })()
        return this.running
    }

    // Saved now, before something that reads the saved draft (the preview,
    // a test, the next step).
    async saveNow() {
        if (this.timer || this.rev !== this.savedRev) await this.save()
        else if (this.saving) await this.running
        return !this.failed
    }

    // Leaving with a change still waiting: send it on the way out.
    flush() {
        if (this.rev === this.savedRev || this.locked) return
        clearTimeout(this.timer)
        this.timer = null
        try {
            fetch(this.saveUrlValue, {
                method: "PATCH", keepalive: true, credentials: "same-origin",
                headers: { "Accept": "application/json", "Content-Type": "application/json", "X-CSRF-Token": this.token() },
                body: JSON.stringify(this.payload())
            })
        } catch (_error) { /* the page is going */ }
    }

    // A link to another page (the next step, Newsletters, anything in the
    // menu) waits for the save, then is followed.
    beforeVisit(event) {
        const link = event.target.closest?.("a[href]")
        if (!link || this.leaving || this.locked) return
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.button > 0 || link.target === "_blank") return
        if (link.getAttribute("href").startsWith("#")) return
        if (this.rev === this.savedRev && !this.saving && !this.timer) return
        event.preventDefault()
        event.stopImmediatePropagation()
        this.saveNow().then(() => {
            this.leaving = true
            link.click()
            this.leaving = false
        })
    }

    token() {
        return document.querySelector('meta[name="csrf-token"]')?.content || ""
    }

    status() {
        if (!this.hasStatusTarget) return
        let words = "Saved"
        let trouble = false
        if (this.locked) { words = this.lockedWords; trouble = true }
        else if (this.failed) { words = "Not saved. Trying again."; trouble = true }
        else if (this.saving || this.timer || this.rev !== this.savedRev) words = "Saving…"
        this.statusTarget.textContent = words
        this.statusTarget.dataset.state = trouble ? "trouble" : (words === "Saved" ? "saved" : "saving")
        this.statusTarget.classList.toggle("text-amber-700", trouble)
        this.statusTarget.classList.toggle("font-medium", trouble)
        this.statusTarget.classList.toggle("text-gray-500", !trouble)
    }

    // What the server kept: the blocks as it cleaned them (taken when
    // nothing has changed since they were sent), and the email drawn again.
    adopt(answer, rev) {
        if (Array.isArray(answer.blocks) && rev === this.rev) {
            const editing = this.editingField()
            const known = new Map(this.blocks.map(block => [block.id, block]))
            this.blocks = answer.blocks.map(block => {
                const mine = known.get(block.id)
                const kept = this.withDefaults(block)
                if (editing && mine && mine.id === editing.id) kept[editing.field] = mine[editing.field]
                return kept
            })
            if (!this.inspectorTarget.contains(document.activeElement)) this.fillInspector()
            this.renderList()
        }
        if (typeof answer.canvas === "string") {
            this.lastCanvas = answer.canvas
            this.applyCanvas(answer.canvas)
        }
    }

    // --- the frame ---

    frameDocument() {
        try { return this.frameTarget.contentDocument } catch (_error) { return null }
    }

    frameReady() {
        const doc = this.frameDocument()
        if (!doc || !doc.querySelector("[data-canvas-blocks]") || doc === this.doc) return
        this.doc = doc
        const style = doc.createElement("style")
        style.textContent = CHROME
        doc.head.appendChild(style)
        try { doc.execCommand("defaultParagraphSeparator", false, "p") } catch (_error) { /* not everywhere */ }
        doc.querySelectorAll("[data-block]").forEach(wrapper => this.raw.set(wrapper.dataset.block, wrapper.innerHTML))
        doc.addEventListener("click", event => this.frameClick(event), true)
        doc.addEventListener("input", event => this.frameInput(event))
        doc.addEventListener("focusout", () => setTimeout(() => this.frameBlur(), 0))
        doc.addEventListener("selectionchange", () => this.frameSelection())
        doc.addEventListener("paste", event => this.framePaste(event))
        doc.addEventListener("keydown", event => this.frameKey(event))
        doc.addEventListener("dragover", event => this.dragOver(event))
        doc.addEventListener("dragleave", event => { if (!event.relatedTarget) this.dragMark(null) })
        doc.addEventListener("drop", event => this.drop(event))
        this.observer?.disconnect()
        if (window.ResizeObserver) {
            this.observer = new ResizeObserver(() => this.size())
            this.observer.observe(doc.body)
        }
        this.syncFrame()
        doc.querySelectorAll("img").forEach(image => image.addEventListener("load", () => this.size()))
    }

    host() {
        return this.doc?.querySelector("[data-canvas-blocks]")
    }

    wrapper(id) {
        return Array.from(this.host()?.children || []).find(node => node.dataset?.block === id)
    }

    // The frame is as tall as the email, so the column scrolls, not the frame.
    size() {
        if (!this.doc) return
        const height = Math.ceil(this.doc.documentElement.getBoundingClientRect().height)
        if (height && Math.abs(height - (this.frameHeight || 0)) > 1) {
            this.frameHeight = height
            this.frameTarget.style.height = `${height}px`
        }
    }

    // The email drawn again by the server: a block whose drawing changed is
    // swapped, except the one being typed in (it is swapped when it is left).
    applyCanvas(html) {
        if (!this.doc) return
        const fresh = new DOMParser().parseFromString(html, "text/html")
        const editing = this.editingField()
        fresh.querySelectorAll("[data-block]").forEach(node => {
            const id = node.dataset.block
            if (editing && editing.id === id) return
            let wrapper = this.wrapper(id)
            if (!wrapper) {
                if (!this.find(id)) return
                wrapper = this.doc.createElement("div")
                wrapper.dataset.block = id
                this.host().appendChild(wrapper)
            }
            // Words typed in place that the server kept as they are stay as
            // they are, so the place in them is never lost.
            const live = wrapper.querySelector("[data-cs-field='text'], [data-cs-field='html']")
            const kept = node.querySelector(node.dataset.type === "heading" ? "h2" : ".words")
            if (live && kept && [ "heading", "text" ].includes(node.dataset.type) && live.innerHTML === kept.innerHTML) {
                this.raw.set(id, node.innerHTML)
                return
            }
            if (this.raw.get(id) !== node.innerHTML || wrapper.querySelector(".cs-adding")) {
                wrapper.dataset.type = node.dataset.type
                wrapper.innerHTML = node.innerHTML
                this.raw.set(id, node.innerHTML)
                wrapper.querySelectorAll("img").forEach(image => image.addEventListener("load", () => this.size()))
            }
        })
        this.syncFrame()
        if (this.focusAfter) {
            const target = this.wrapper(this.focusAfter)?.querySelector("[data-cs-field]")
            this.wrapper(this.focusAfter)?.scrollIntoView({ block: "nearest", behavior: "smooth" })
            this.focusAfter = null
            if (target && this.wide()) target.focus()
        }
    }

    // The frame follows the list of blocks: the same blocks in the same
    // order, the selected one marked, a "+" line between each, and the words
    // that are typed in place made typable.
    syncFrame() {
        const host = this.host()
        if (!host) return
        host.querySelectorAll(".cs-plus, .cs-empty, .cs-bar").forEach(node => node.remove())
        const wrappers = new Map(Array.from(host.children).filter(node => node.dataset?.block).map(node => [node.dataset.block, node]))
        // A block already in its place is left where it is: moving it would
        // lose the place in the words being typed in it.
        let cursor = host.firstElementChild
        this.blocks.forEach(block => {
            let wrapper = wrappers.get(block.id)
            if (!wrapper) {
                wrapper = this.doc.createElement("div")
                wrapper.dataset.block = block.id
                wrapper.dataset.type = block.type
                wrapper.innerHTML = `<div class="cs-adding">Adding…</div>`
            }
            wrappers.delete(block.id)
            if (wrapper === cursor) cursor = cursor.nextElementSibling
            else host.insertBefore(wrapper, cursor)
            wrapper.classList.toggle("cs-selected", block.id === this.selected)
            this.dress(wrapper, block)
        })
        wrappers.forEach((wrapper, id) => { wrapper.remove(); this.raw.delete(id) })
        if (this.blocks.length === 0) {
            const empty = this.doc.createElement("div")
            empty.className = "cs-empty"
            empty.textContent = "This email has nothing in it yet. Add a block to start."
            host.appendChild(empty)
        }
        const selectedAt = this.blocks.findIndex(block => block.id === this.selected)
        const children = Array.from(host.children).filter(node => node.dataset?.block)
        for (let index = 0; index <= this.blocks.length; index++) {
            const plus = this.doc.createElement("div")
            plus.className = "cs-plus"
            plus.dataset.index = String(index)
            plus.contentEditable = "false"
            plus.title = "Add a block here"
            plus.innerHTML = "<span><i></i><b>+</b><i></i></span>"
            if (index === this.blocks.length) plus.classList.add("cs-last")
            if (selectedAt >= 0 && (index === selectedAt || index === selectedAt + 1)) plus.classList.add("cs-near")
            if (this.insertAt === index) plus.classList.add("cs-here")
            host.insertBefore(plus, children[index] || null)
        }
        this.placeBar()
        this.size()
    }

    dress(wrapper, block) {
        const make = (element, field, placeholder) => {
            if (!element) return
            element.setAttribute("contenteditable", field === "html" ? "true" : "plaintext-only")
            element.dataset.csField = field
            element.spellcheck = true
            if (placeholder) element.dataset.placeholder = placeholder
        }
        if (block.type === "heading") make(wrapper.querySelector("h2"), "text", "Heading")
        // An email started from a template may have a marked spot: the place
        // for the words written each time.
        if (block.type === "text") make(wrapper.querySelector(".words"), "html", block.spot ? "Your words go here" : "Write here")
        wrapper.querySelectorAll("[data-edit]").forEach(element => make(element, element.dataset.edit))
    }

    placeBar() {
        const block = this.find(this.selected)
        const wrapper = block && this.wrapper(block.id)
        if (!wrapper) return
        const index = this.blocks.indexOf(block)
        const bar = this.doc.createElement("div")
        bar.className = "cs-bar"
        bar.contentEditable = "false"
        const name = this.doc.createElement("span")
        name.textContent = this.labelsValue[block.type] || "Block"
        bar.appendChild(name)
        const button = (words, action, title, off) => {
            const element = this.doc.createElement("button")
            element.type = "button"
            element.textContent = words
            element.title = title
            element.setAttribute("aria-label", title)
            element.dataset.do = action
            if (off) element.disabled = true
            bar.appendChild(element)
        }
        button("↑", "up", "Move this block up", index === 0)
        button("↓", "down", "Move this block down", index === this.blocks.length - 1)
        button("Duplicate", "duplicate", "Duplicate this block")
        button("Remove", "remove", "Remove this block")
        wrapper.appendChild(bar)
    }

    frameClick(event) {
        const target = event.target
        if (target.closest("a")) event.preventDefault()
        const action = target.closest(".cs-bar button")
        if (action) {
            event.preventDefault()
            if (!action.disabled) this.act(action.dataset.do)
            return
        }
        if (target.closest(".cs-bar")) return
        const plus = target.closest(".cs-plus")
        if (plus) { this.openAdder(parseInt(plus.dataset.index, 10), plus); return }
        this.closeAdder()
        const wrapper = target.closest("[data-block]")
        if (wrapper) this.select(wrapper.dataset.block)
        else this.select(null)
    }

    frameInput(event) {
        const element = event.target.closest?.("[data-cs-field]")
        const wrapper = element?.closest("[data-block]")
        const block = wrapper && this.find(wrapper.dataset.block)
        if (!block) return
        const field = element.dataset.csField
        if (field === "html") {
            const empty = element.textContent.trim() === "" && !element.querySelector("img")
            block.html = empty ? "" : element.innerHTML
            if (empty && element.innerHTML !== "") element.innerHTML = ""
        } else {
            block[field] = element.textContent.replace(/\s+/g, " ")
        }
        this.mirror(block, field)
        this.size()
        this.changed(900)
    }

    // The block being typed in on the email, if any.
    editingField() {
        const active = this.doc?.activeElement
        const element = active?.closest?.("[data-cs-field]")
        const wrapper = element?.closest("[data-block]")
        return wrapper ? { id: wrapper.dataset.block, field: element.dataset.csField } : null
    }

    // Leaving the words: the server's drawing of them is put in now.
    frameBlur() {
        if (this.editingField() || !this.lastCanvas) return
        if (this.rev === this.savedRev && !this.saving) this.applyCanvas(this.lastCanvas)
    }

    frameSelection() {
        const selection = this.doc.getSelection()
        if (!selection || selection.rangeCount === 0) return
        const node = selection.anchorNode
        const element = (node?.nodeType === 1 ? node : node?.parentElement)?.closest?.("[data-cs-field]")
        if (!element) return
        const id = element.closest("[data-block]")?.dataset.block
        this.lastField = { kind: "frame", element, id, field: element.dataset.csField, range: selection.getRangeAt(0).cloneRange() }
        if (id && id !== this.selected) this.select(id)
    }

    // Pasted words come in plain, so another page's styling never does.
    framePaste(event) {
        if (!event.target.closest?.("[data-cs-field]")) return
        event.preventDefault()
        const words = (event.clipboardData || window.clipboardData)?.getData("text/plain") || ""
        this.doc.execCommand("insertText", false, words)
    }

    frameKey(event) {
        const element = event.target.closest?.("[data-cs-field]")
        if (event.key === "Escape") {
            element?.blur()
            this.select(null)
        } else if (event.key === "Enter" && element && element.dataset.csField !== "html" && element.dataset.csField !== "description") {
            event.preventDefault()
            element.blur()
        } else if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "s") {
            event.preventDefault()
            this.save()
        }
    }

    // --- blocks ---

    find(id) {
        return id ? this.blocks.find(block => block.id === id) : null
    }

    withDefaults(block) {
        // A show block from before its settings: the poster on top, with the
        // tagline and description, which is how it was always drawn.
        const given = this.defaultsValue[block.type] || {}
        if (block.type === "show") return { layout: "top", parts: ["tagline", "description"], ...given, ...block }
        if (block.type === "shows") return { mode: "pick", show_ids: [], days: 30, layout: "list", ...given, ...block }
        return { ...given, ...block }
    }

    fresh(kind) {
        const id = Array.from(crypto.getRandomValues(new Uint8Array(4))).map(byte => byte.toString(16).padStart(2, "0")).join("")
        const block = { id, type: kind }
        if (kind === "show") Object.assign(block, { layout: "beside", parts: ["tagline", "description", "price", "seats"] })
        if (kind === "shows") Object.assign(block, { mode: "pick", show_ids: [], days: 30, heading: "", layout: "list" })
        Object.assign(block, JSON.parse(JSON.stringify(this.defaultsValue[kind] || {})))
        if (kind === "follow") {
            const first = this.panelTargets.find(panel => panel.dataset.kind === "follow")?.content.querySelector("[data-field='list_id'] option")
            if (first) block.list_id = first.value
        }
        return block
    }

    select(id, { open = true } = {}) {
        const changed = id !== this.selected
        this.selected = this.find(id) ? id : null
        if (changed) {
            this.closeAdder()
            this.fillInspector()
            this.syncFrame()
            this.renderList()
        }
        if (this.selected && open && !this.wide()) this.openSheet()
    }

    // A block chosen in the list (below xl): it opens in a sheet.
    open(event) {
        this.select(event.currentTarget.dataset.id)
        if (!this.wide()) this.openSheet()
    }

    // "Add": from the rail, from the list under a "+" line, or from the
    // sheet of blocks on a phone.
    add(event) {
        const kind = event.currentTarget.dataset.kind
        const after = this.blocks.findIndex(block => block.id === this.selected)
        const index = this.insertAt ?? (after >= 0 ? after + 1 : this.blocks.length)
        this.insert(kind, index)
    }

    insert(kind, index) {
        if (!this.labelsValue[kind]) return
        const block = this.fresh(kind)
        this.blocks.splice(Math.max(0, Math.min(index, this.blocks.length)), 0, block)
        this.insertAt = null
        this.closeAdder()
        this.selected = block.id
        this.focusAfter = block.id
        this.fillInspector()
        this.syncFrame()
        this.changed(0)
        if (!this.wide()) this.openSheet()
    }

    // The buttons on the selected block's bar, and the same ones in a sheet.
    act(action) {
        const block = this.find(this.selected)
        if (!block) return
        const index = this.blocks.indexOf(block)
        if (action === "up" && index > 0) {
            this.blocks.splice(index - 1, 0, this.blocks.splice(index, 1)[0])
        } else if (action === "down" && index < this.blocks.length - 1) {
            this.blocks.splice(index + 1, 0, this.blocks.splice(index, 1)[0])
        } else if (action === "duplicate") {
            const copy = { ...JSON.parse(JSON.stringify(block)), id: this.fresh(block.type).id }
            this.blocks.splice(index + 1, 0, copy)
            this.selected = copy.id
            this.fillInspector()
        } else if (action === "remove") {
            this.removed = { block, index }
            this.blocks.splice(index, 1)
            this.selected = null
            this.closeSheet()
            this.fillInspector()
            if (this.hasUndoTarget) {
                this.undoWordsTarget.textContent = `${this.labelsValue[block.type] || "The block"} was removed.`
                this.undoTarget.classList.remove("hidden")
            }
        } else {
            return
        }
        this.syncFrame()
        this.changed(action === "remove" || action === "duplicate" ? 0 : 250)
    }

    blockAction(event) {
        this.act(event.currentTarget.dataset.do)
    }

    // The last block removed comes back where it was.
    undo() {
        if (!this.removed) return
        const { block, index } = this.removed
        this.removed = null
        this.blocks.splice(Math.min(index, this.blocks.length), 0, block)
        this.undoTarget.classList.add("hidden")
        this.selected = block.id
        this.fillInspector()
        this.syncFrame()
        this.changed(0)
    }

    // --- adding at a spot ---

    openAdder(index, plus) {
        this.insertAt = index
        this.syncFrame()
        const adder = this.adderTarget
        adder.classList.remove("hidden")
        if (this.wide() && plus) {
            const frame = this.frameTarget.getBoundingClientRect()
            const line = this.doc.querySelector(`.cs-plus[data-index="${index}"]`)?.getBoundingClientRect() || plus.getBoundingClientRect()
            const width = adder.offsetWidth || 320
            const left = Math.min(window.innerWidth - width - 12, Math.max(12, frame.left + line.left + line.width / 2 - width / 2))
            let top = frame.top + line.top + 14
            if (top + adder.offsetHeight > window.innerHeight - 12) top = Math.max(12, frame.top + line.top - adder.offsetHeight - 14)
            adder.style.left = `${left}px`
            adder.style.top = `${top}px`
        } else {
            adder.style.left = ""
            adder.style.top = ""
            this.backdropTarget.classList.remove("hidden")
        }
    }

    // "Add a block" under the list (below xl): at the end.
    addAtEnd() {
        this.selected = null
        this.openAdder(this.blocks.length, null)
    }

    closeAdder() {
        if (!this.hasAdderTarget || this.adderTarget.classList.contains("hidden")) { this.insertAt = null; return }
        this.adderTarget.classList.add("hidden")
        this.insertAt = null
        if (!this.sheetOpen) this.backdropTarget.classList.add("hidden")
        this.syncFrame()
    }

    // A click anywhere else closes the list of blocks to add and the name menu.
    away(event) {
        if (this.hasAdderTarget && !this.adderTarget.contains(event.target) && !event.target.closest("[data-adder-opener]")) this.closeAdder()
        if (this.hasFillMenuTarget && !event.target.closest("[data-fill]")) this.fillMenuTarget.classList.add("hidden")
    }

    // Dragging a kind from the rail onto the email.
    dragStart(event) {
        this.dragKind = event.currentTarget.dataset.kind
        event.dataTransfer.effectAllowed = "copy"
        event.dataTransfer.setData("text/plain", this.dragKind)
        this.doc?.body.classList.add("cs-dragging")
    }

    dragEnd() {
        this.dragKind = null
        this.doc?.body.classList.remove("cs-dragging")
        this.dragMark(null)
    }

    dragOver(event) {
        if (!this.dragKind) return
        event.preventDefault()
        event.dataTransfer.dropEffect = "copy"
        this.dragMark(this.spotAt(event.clientY))
    }

    drop(event) {
        if (!this.dragKind) return
        event.preventDefault()
        const index = this.spotAt(event.clientY)
        const kind = this.dragKind
        this.dragEnd()
        this.insert(kind, index)
    }

    // Which gap between blocks a point over the email is nearest.
    spotAt(y) {
        const wrappers = this.blocks.map(block => this.wrapper(block.id)).filter(Boolean)
        for (let index = 0; index < wrappers.length; index++) {
            const box = wrappers[index].getBoundingClientRect()
            if (y < box.top + box.height / 2) return index
        }
        return wrappers.length
    }

    dragMark(index) {
        this.doc?.querySelectorAll(".cs-plus").forEach(plus => plus.classList.toggle("cs-here", index !== null && plus.dataset.index === String(index)))
    }

    // --- the panel for the selected block ---

    fillInspector() {
        if (!this.hasPanelsTarget) return
        const block = this.find(this.selected)
        this.panelsTarget.innerHTML = ""
        this.settingsTarget.classList.toggle("hidden", !!block)
        if (this.hasBlockActionsTarget) this.blockActionsTarget.classList.toggle("hidden", !block)
        this.inspectorTitleTarget.textContent = block ? (this.labelsValue[block.type] || "Block") : this.nothingValue
        if (!block) { this.closeSheet(); return }
        const template = this.panelTargets.find(panel => panel.dataset.kind === block.type)
        if (!template) return
        this.panelsTarget.appendChild(template.content.cloneNode(true))
        const root = this.panelsTarget
        root.querySelectorAll("[data-field]").forEach(field => { field.value = block[field.dataset.field] ?? "" })
        root.querySelectorAll("[data-array]").forEach(box => { box.checked = (block[box.dataset.array] || []).map(String).includes(box.value) })
        root.querySelectorAll("[data-html]").forEach(editor => { editor.innerHTML = block[editor.dataset.html] || "" })
        const picture = root.querySelector("[data-image-thumb]")
        if (picture) {
            const url = this.images[String(block.image_id)]
            picture.classList.toggle("hidden", !url)
            if (url) picture.src = url
            root.querySelector("[data-image-words]").textContent = url ? "Change the picture" : "Choose a picture"
        }
        const production = root.querySelector("[data-production-select]")
        if (production) {
            const chosen = Array.from(root.querySelectorAll("[data-field='show_id'] option")).find(option => option.value === String(block.show_id ?? ""))
            production.value = chosen?.dataset.production || ""
            this.filterDates(root)
            root.querySelector("[data-field='show_id']").value = block.show_id ?? ""
        }
        this.paint(root, block)
    }

    // What in the panel depends on the block: the pressed choice, and the
    // parts shown only for one setting.
    paint(root, block) {
        root.querySelectorAll("[data-choice]").forEach(group => {
            group.querySelectorAll("[data-value]").forEach(button => {
                const on = String(block[group.dataset.choice] ?? "") === button.dataset.value
                button.classList.remove(...ON, ...OFF)
                button.classList.add(...(on ? ON : OFF))
                button.setAttribute("aria-pressed", String(on))
            })
        })
        root.querySelectorAll("[data-when]").forEach(part => {
            const [field, value] = part.dataset.when.split("=")
            part.classList.toggle("hidden", String(block[field] ?? "") !== value)
        })
        root.querySelectorAll("[data-unless]").forEach(part => {
            const [field, value] = part.dataset.unless.split("=")
            part.classList.toggle("hidden", String(block[field] ?? "") === value)
        })
        root.querySelectorAll("[data-present]").forEach(part => part.classList.toggle("hidden", !block[part.dataset.present]))
    }

    // A show's dates are the ones of the production chosen above them.
    filterDates(root) {
        const production = root.querySelector("[data-production-select]").value
        root.querySelectorAll("[data-field='show_id'] option").forEach(option => {
            const fits = !option.value || option.dataset.production === production
            option.hidden = !fits
            option.disabled = !fits
        })
    }

    // Anything typed or chosen in the panel.
    field(event) {
        const block = this.find(this.selected)
        const element = event.target
        if (!block || element.type === "file") return
        const root = this.panelsTarget
        let wait = 250
        if (element.matches("[data-production-select]")) {
            this.filterDates(root)
            const dates = root.querySelector("[data-field='show_id']")
            const first = Array.from(dates.options).find(option => option.value && !option.disabled)
            dates.value = first ? first.value : ""
            block.show_id = dates.value
            // The words written for another show don't follow to this one.
            delete block.description
        } else if (element.dataset.array) {
            block[element.dataset.array] = Array.from(root.querySelectorAll(`[data-array="${element.dataset.array}"]`)).filter(box => box.checked).map(box => box.value)
        } else if (element.dataset.field) {
            if (event.type === "change" && element.matches("input[type=text], textarea")) return
            block[element.dataset.field] = element.value
            if (element.dataset.field === "show_id") delete block.description
            if (element.matches("input[type=text], textarea")) wait = 700
        } else if (element.dataset.html) {
            if (event.type !== "input") return
            block[element.dataset.html] = element.textContent.trim() === "" ? "" : element.innerHTML
            wait = 900
        } else {
            return
        }
        this.paint(root, block)
        this.changed(wait)
    }

    // One of a few choices (the layout, picked dates or everything coming up).
    choose(event) {
        event.preventDefault()
        const block = this.find(this.selected)
        const group = event.currentTarget.closest("[data-choice]")
        if (!block || !group) return
        block[group.dataset.choice] = event.currentTarget.dataset.value
        this.paint(this.panelsTarget, block)
        this.changed(150)
    }

    // "Use the show's own description again."
    clear(event) {
        const block = this.find(this.selected)
        if (!block) return
        delete block[event.currentTarget.dataset.field]
        this.paint(this.panelsTarget, block)
        this.changed(0)
    }

    // Words typed on the email show in the panel's own field, when it has one.
    mirror(block, field) {
        if (block.id !== this.selected || !this.hasPanelsTarget) return
        const input = this.panelsTarget.querySelector(`[data-field="${field}"]`)
        if (input && input !== document.activeElement) input.value = block[field] ?? ""
        this.paint(this.panelsTarget, block)
    }

    async upload(event) {
        const input = event.currentTarget
        const block = this.find(this.selected)
        const holder = input.closest("[data-image-field]")
        const file = input.files[0]
        if (!file || !block) return
        const error = holder.querySelector("[data-image-error]")
        const words = holder.querySelector("[data-image-words]")
        error.classList.add("hidden")
        words.textContent = "Adding the picture…"
        const data = new FormData()
        data.append("image", file)
        try {
            const response = await fetch(this.imageUrlValue, {
                method: "POST", headers: { "Accept": "application/json", "X-CSRF-Token": this.token() }, body: data, credentials: "same-origin"
            })
            const answer = await response.json().catch(() => ({}))
            if (!response.ok || !answer.id) throw new Error(answer.error || "The picture couldn't be added. Try again.")
            block.image_id = answer.id
            this.images[String(answer.id)] = answer.url
            const thumb = holder.querySelector("[data-image-thumb]")
            thumb.src = answer.url
            thumb.classList.remove("hidden")
            words.textContent = "Change the picture"
            this.changed(0)
        } catch (problem) {
            error.textContent = problem.message
            error.classList.remove("hidden")
            words.textContent = block.image_id ? "Change the picture" : "Choose a picture"
        } finally {
            input.value = ""
        }
    }

    // --- the sheet (below xl) ---

    openSheet() {
        this.sheetOpen = true
        this.inspectorTarget.dataset.open = "true"
        this.backdropTarget.classList.remove("hidden")
    }

    closeSheet() {
        if (!this.sheetOpen) return
        this.sheetOpen = false
        delete this.inspectorTarget.dataset.open
        this.backdropTarget.classList.add("hidden")
    }

    // "Done", the X, and the dimmed page behind a sheet.
    done() {
        this.closeSheet()
        if (this.hasAdderTarget) this.closeAdder()
        if (!this.wide()) this.select(null, { open: false })
    }

    // --- the list of blocks (below xl) ---

    renderList() {
        if (!this.hasListTarget) return
        const list = this.listTarget
        list.innerHTML = ""
        this.blocks.forEach(block => {
            const row = document.createElement("button")
            row.type = "button"
            row.dataset.id = block.id
            row.dataset.action = "click->email-editor#open"
            row.className = "flex w-full items-center gap-3 px-4 py-3 text-left hover:bg-gray-50 cursor-pointer"
            const words = document.createElement("span")
            words.className = "min-w-0 flex-1"
            const name = document.createElement("span")
            name.className = "block text-sm font-semibold text-gray-900"
            name.textContent = this.labelsValue[block.type] || "Block"
            const line = document.createElement("span")
            line.className = "block text-xs text-gray-500 truncate"
            line.textContent = this.summary(block)
            words.append(name, line)
            const arrow = document.createElement("span")
            arrow.className = "text-gray-400"
            arrow.setAttribute("aria-hidden", "true")
            arrow.textContent = "›"
            row.append(words, arrow)
            list.appendChild(row)
        })
        if (this.blocks.length === 0) {
            const empty = document.createElement("p")
            empty.className = "px-4 py-5 text-sm text-gray-500"
            empty.textContent = "This email has nothing in it yet. Add a block to start."
            list.appendChild(empty)
        }
    }

    // One line about a block, for its row in the list.
    summary(block) {
        const plain = html => { const holder = document.createElement("div"); holder.innerHTML = html || ""; return holder.textContent.replace(/\s+/g, " ").trim() }
        const option = (kind, field, value) => {
            const panel = this.panelTargets.find(target => target.dataset.kind === kind)
            const found = panel && Array.from(panel.content.querySelectorAll(`[data-field="${field}"] option`)).find(item => item.value === String(value ?? ""))
            return found && found.value ? (found.dataset.summary || found.textContent.trim()) : ""
        }
        switch (block.type) {
        case "heading": return block.text || "No words yet"
        case "text": return plain(block.html) || "No words yet"
        case "image": return block.alt || (block.image_id ? "A picture" : "No picture yet")
        case "button": return block.label || "No words yet"
        case "show": return option("show", "show_id", block.show_id) || "No show chosen yet"
        case "shows": {
            if (block.mode === "upcoming") return `Everything in the next ${block.days || 30} days`
            const count = (block.show_ids || []).length
            return count === 0 ? "No dates ticked yet" : (count === 1 ? "1 date" : `${count} dates`)
        }
        case "course": return option("course", "course_offering_id", block.course_offering_id) || "No course chosen yet"
        case "discount": return block.code || "No code yet"
        case "quote": return block.text || "No words yet"
        case "follow": return block.label || option("follow", "list_id", block.list_id)
        default: return ""
        }
    }

    // --- a reader's first name, and the few ways to mark words ---

    // Where the typing was last: a field on this page, or words on the email.
    focused(event) {
        const field = event.target
        if (field.closest?.("[data-fill]")) return
        if (field.matches?.("input[type=text], textarea")) this.lastField = { kind: "input", element: field }
    }

    parentSelection() {
        const selection = document.getSelection()
        if (!selection || selection.rangeCount === 0) return
        const node = selection.anchorNode
        const element = (node?.nodeType === 1 ? node : node?.parentElement)?.closest?.("[data-html]")
        if (element && this.element.contains(element)) this.lastField = { kind: "rich", element, range: selection.getRangeAt(0).cloneRange() }
    }

    toggleFill(event) {
        event.preventDefault()
        this.fillMenuTarget.classList.toggle("hidden")
    }

    // Keeps the place in the words while a button beside them is pressed.
    keep(event) {
        event.preventDefault()
    }

    fill(event) {
        const name = event.currentTarget.dataset.name
        const missing = name === "first_name" && this.hasFillMissingTarget ? this.fillMissingTarget.value.trim().replace(/[{}|]/g, "") : ""
        this.put(missing ? `{{${name}|${missing}}}` : `{{${name}}}`)
        this.fillMenuTarget.classList.add("hidden")
    }

    // Puts words where the typing was last.
    put(words) {
        const last = this.current()
        const there = !!last
        if (!there || last.kind === "input") {
            const field = there ? last.element : this.subjectTarget
            const start = field.selectionStart ?? field.value.length
            const end = field.selectionEnd ?? field.value.length
            field.value = field.value.slice(0, start) + words + field.value.slice(end)
            field.focus()
            field.setSelectionRange(start + words.length, start + words.length)
            field.dispatchEvent(new Event("input", { bubbles: true }))
            return
        }
        this.restore(last).execCommand("insertText", false, words)
    }

    // Where the typing was last, if it is still on the page. Words on the
    // email that were drawn again since are found again, at their end.
    current() {
        const last = this.lastField
        if (!last) return null
        if (last.kind !== "frame") return document.contains(last.element) ? last : null
        if (this.doc?.contains(last.element)) return last
        const element = this.wrapper(last.id)?.querySelector(`[data-cs-field="${last.field}"]`)
        if (!element) return null
        const range = this.doc.createRange()
        range.selectNodeContents(element)
        range.collapse(false)
        this.lastField = { ...last, element, range }
        return this.lastField
    }

    // The selection as it was in the words last typed in; answers their document.
    restore(last) {
        const doc = last.kind === "frame" ? this.doc : document
        last.element.focus()
        if (last.range) {
            const selection = doc.getSelection()
            selection.removeAllRanges()
            selection.addRange(last.range)
        }
        return doc
    }

    richField() {
        const last = this.current()
        if (!last || last.kind === "input") return null
        const field = last.kind === "frame" ? last.field : "html"
        return field === "html" ? last : null
    }

    // Bold, italic, a list: on the words selected in the text being written.
    format(event) {
        const last = this.richField()
        if (!last) return
        this.restore(last).execCommand(event.currentTarget.dataset.command, false, null)
    }

    link(event) {
        const last = this.richField()
        const input = event.currentTarget.closest("[data-link]")?.querySelector("input")
        if (!last || !input) return
        let url = input.value.trim()
        if (!url) return
        if (!/^[a-z][a-z0-9+.-]*:/i.test(url)) url = `https://${url}`
        const doc = this.restore(last)
        if (doc.getSelection().isCollapsed) doc.execCommand("insertHTML", false, `<a href="${url.replace(/"/g, "&quot;")}">${url.replace(/[<>&]/g, "")}</a>`)
        else doc.execCommand("createLink", false, url)
        input.value = ""
    }

    unlink() {
        const last = this.richField()
        if (last) this.restore(last).execCommand("unlink", false, null)
    }
}
