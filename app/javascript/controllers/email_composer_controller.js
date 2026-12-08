import { Controller } from "@hotwired/stimulus"

// The newsletter composer (newsletters plan, step 4). The email is a list
// of block cards inside one form. Blocks are added from a template, moved by
// dragging their handle or with the up and down buttons, and removed. Every
// change saves the whole form a moment later (the server answers JSON), and
// the preview beside it is drawn again from what was saved, so it is always
// the email a reader would get.
export default class extends Controller {
    static targets = ["form", "list", "block", "template", "empty", "status", "preview", "device", "dark", "reader",
        "subject", "preheader", "inboxSubject", "inboxPreheader", "fillName", "fillMissing", "count"]
    static values = { saveUrl: String, previewUrl: String, imageUrl: String }

    connect() {
        this.timer = null
        this.saving = false
        this.again = false
        this.lastField = null
        // The Dark mode switch starts off. A browser that puts it back on (the
        // Back button) gets the dark preview its switch shows.
        this.isDark = this.hasDarkTarget && this.darkTarget.checked
        this.leaving = this.flush.bind(this)
        window.addEventListener("beforeunload", this.leaving)
        this.inbox()
        if (this.isDark) this.redraw()
    }

    disconnect() {
        window.removeEventListener("beforeunload", this.leaving)
        clearTimeout(this.timer)
    }

    // --- saving ---

    changed() {
        this.inbox()
        this.say("Saving…")
        clearTimeout(this.timer)
        this.timer = setTimeout(() => this.save(), 900)
    }

    async save() {
        clearTimeout(this.timer)
        this.timer = null
        if (this.saving) { this.again = true; return }
        this.saving = true
        try {
            const response = await fetch(this.saveUrlValue, {
                method: "POST",
                headers: { "Accept": "application/json", "X-CSRF-Token": this.token() },
                body: new FormData(this.formTarget),
                credentials: "same-origin"
            })
            const answer = await response.json().catch(() => ({}))
            if (response.ok && answer.saved) {
                this.say("Saved")
                if (answer.count_words && this.hasCountTarget) this.countTargets.forEach(el => { el.textContent = answer.count_words })
                this.redraw()
            } else {
                this.say(answer.error || "Couldn't save. Check your connection.")
            }
        } catch (_error) {
            this.say("Couldn't save. Check your connection.")
        } finally {
            this.saving = false
            if (this.again) { this.again = false; this.save() }
        }
    }

    // Saved now, before something that reads the saved draft (a test).
    async saveNow() {
        if (this.timer || this.saving) await this.save()
    }

    // Leaving the page with a change still waiting: send it on the way out.
    flush() {
        if (!this.timer) return
        clearTimeout(this.timer)
        this.timer = null
        const data = new FormData(this.formTarget)
        data.set("authenticity_token", this.token())
        navigator.sendBeacon?.(this.saveUrlValue + (this.saveUrlValue.includes("?") ? "&" : "?") + "format=json", data)
    }

    // The form's own buttons post it whole, so nothing is left waiting.
    submitting() {
        clearTimeout(this.timer)
        this.timer = null
    }

    token() {
        return document.querySelector('meta[name="csrf-token"]')?.content || ""
    }

    say(words) {
        if (this.hasStatusTarget) this.statusTarget.textContent = words
    }

    // --- the preview ---

    redraw() {
        if (!this.hasPreviewTarget) return
        const frame = this.previewTarget
        let top = 0
        try { top = frame.contentWindow.scrollY } catch (_error) { top = 0 }
        const url = new URL(this.previewUrlValue, window.location.origin)
        if (this.isDark) url.searchParams.set("dark", "1")
        if (this.hasReaderTarget && this.readerTarget.value) url.searchParams.set("follower_id", this.readerTarget.value)
        url.searchParams.set("t", Date.now())
        frame.addEventListener("load", () => {
            try { frame.contentWindow.scrollTo(0, top) } catch (_error) { /* another page */ }
        }, { once: true })
        frame.src = url.toString()
    }

    // The computer and phone buttons: the chosen one is pressed and pink,
    // and the preview takes that screen's width.
    device(event) {
        const chosen = event.currentTarget
        this.deviceTargets.forEach(button => {
            const on = button === chosen
            button.setAttribute("aria-pressed", String(on))
            button.classList.toggle("bg-pink-500", on)
            button.classList.toggle("text-white", on)
            button.classList.toggle("bg-gray-100", !on)
            button.classList.toggle("text-gray-700", !on)
            button.classList.toggle("hover:bg-gray-200", !on)
        })
        this.previewTarget.style.maxWidth = chosen.dataset.device === "phone" ? "390px" : ""
    }

    // The Dark mode switch: the preview is drawn again, dark or light.
    dark(event) {
        this.isDark = event.currentTarget.checked
        this.redraw()
    }

    // The "Read as" menu (The Scouting Report's alone): the preview and the
    // inbox line are drawn again as the chosen reader gets them.
    reader() {
        this.inbox()
        this.redraw()
    }

    // The inbox line, as it is typed: fill-ins read as the chosen reader's
    // name where there is a "Read as" menu, or the word for when it's missing.
    inbox() {
        if (!this.hasInboxSubjectTarget) return
        const option = this.hasReaderTarget ? this.readerTarget.selectedOptions[0] : null
        const first = option ? option.dataset.first : ""
        const filled = (words) => words.replace(/\{\{\s*([a-z_]+)\s*(?:\|\s*([^}]*?)\s*)?\}\}/g, (_all, name, missing) => {
            if (name === "first_name" && first) return first
            return missing || this.missingFor(name)
        })
        this.inboxSubjectTarget.textContent = filled(this.subjectTarget.value) || "No subject yet"
        this.inboxPreheaderTarget.textContent = filled(this.preheaderTarget.value)
    }

    missingFor(name) {
        if (!this.hasFillNameTarget) return ""
        const option = Array.from(this.fillNameTarget.options).find(o => o.value === name)
        return option ? option.dataset.missing : ""
    }

    // --- blocks ---

    add(event) {
        const kind = event.currentTarget.dataset.kind
        const template = this.templateTargets.find(t => t.dataset.kind === kind)
        if (!template) return
        const id = Math.random().toString(16).slice(2, 10)
        const holder = document.createElement("div")
        holder.innerHTML = template.innerHTML.replaceAll("__ID__", id)
        const card = holder.firstElementChild
        this.listTarget.appendChild(card)
        this.tidy()
        card.scrollIntoView({ behavior: "smooth", block: "center" })
        const first = card.querySelector("input[type=text], textarea, trix-editor, select")
        if (first) setTimeout(() => first.focus({ preventScroll: true }), 50)
        this.changed()
    }

    remove(event) {
        event.currentTarget.closest("[data-block-id]").remove()
        this.tidy()
        this.changed()
    }

    up(event) {
        const card = event.currentTarget.closest("[data-block-id]")
        const before = card.previousElementSibling
        if (before) { this.listTarget.insertBefore(card, before); this.changed() }
    }

    down(event) {
        const card = event.currentTarget.closest("[data-block-id]")
        const after = card.nextElementSibling
        if (after) { this.listTarget.insertBefore(after, card); this.changed() }
    }

    tidy() {
        if (this.hasEmptyTarget) this.emptyTarget.classList.toggle("hidden", this.blockTargets.length > 0)
    }

    dragStart(event) {
        this.dragged = event.currentTarget.closest("[data-block-id]")
        event.dataTransfer.effectAllowed = "move"
        event.dataTransfer.setData("text/plain", this.dragged.dataset.blockId)
        event.dataTransfer.setDragImage(this.dragged, 16, 16)
        requestAnimationFrame(() => this.dragged?.classList.add("opacity-40"))
    }

    dragOver(event) {
        if (!this.dragged) return
        event.preventDefault()
        const over = event.target.closest?.("[data-block-id]")
        if (!over || over === this.dragged || over.parentElement !== this.listTarget) return
        const box = over.getBoundingClientRect()
        const after = event.clientY > box.top + box.height / 2
        this.listTarget.insertBefore(this.dragged, after ? over.nextElementSibling : over)
    }

    drop(event) {
        if (this.dragged) event.preventDefault()
    }

    dragEnd() {
        if (!this.dragged) return
        this.dragged.classList.remove("opacity-40")
        this.dragged = null
        this.changed()
    }

    // "Several shows": dates picked by hand, or everything coming up.
    showsMode(event) {
        const box = event.currentTarget.closest("[data-shows-mode]")
        const upcoming = event.currentTarget.value === "upcoming"
        box.querySelector("[data-shows-pick]").classList.toggle("hidden", upcoming)
        box.querySelector("[data-shows-upcoming]").classList.toggle("hidden", !upcoming)
    }

    // --- pictures ---

    noFiles(event) {
        event.preventDefault()
    }

    async upload(event) {
        const input = event.currentTarget
        const field = input.closest("[data-image-field]")
        const file = input.files[0]
        if (!file) return
        const error = field.querySelector("[data-image-error]")
        const words = field.querySelector("[data-image-words]")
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
            field.querySelector("[data-image-id]").value = answer.id
            const thumb = field.querySelector("[data-image-thumb]")
            thumb.src = answer.url
            thumb.classList.remove("hidden")
            words.textContent = "Change the picture"
            this.changed()
        } catch (problem) {
            error.textContent = problem.message
            error.classList.remove("hidden")
            words.textContent = "Choose a picture"
        } finally {
            input.value = ""
        }
    }

    // --- fill-ins ---

    focused(event) {
        const field = event.target
        if (field.matches?.("trix-editor") || (field.matches?.("input[type=text], textarea") && field.name)) this.lastField = field
    }

    fillChosen() {
        const option = this.fillNameTarget.selectedOptions[0]
        this.fillMissingTarget.value = option ? option.dataset.missing : ""
    }

    insertFill() {
        const name = this.fillNameTarget.value
        const missing = this.fillMissingTarget.value.trim().replace(/[{}|]/g, "")
        const words = missing ? `{{${name}|${missing}}}` : `{{${name}}}`
        const field = this.lastField && document.contains(this.lastField) ? this.lastField : this.subjectTarget
        if (field.matches("trix-editor")) {
            field.editor.insertString(words)
            field.focus()
        } else {
            const start = field.selectionStart ?? field.value.length
            const end = field.selectionEnd ?? field.value.length
            field.value = field.value.slice(0, start) + words + field.value.slice(end)
            field.focus()
            field.setSelectionRange(start + words.length, start + words.length)
        }
        this.changed()
    }
}
