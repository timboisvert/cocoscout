import { Controller } from "@hotwired/stimulus"

// Your look (Newsletters, Templates): every choice saves by itself, with no
// Save button, and the sample email beside the choices is drawn again after
// each save. The sample is the real email (the mailer's own output in a
// frame), seen as on a computer, on a phone, or in dark mode.
export default class extends Controller {
    static targets = ["form", "saved", "frame", "stage", "darkNote", "view", "check", "error", "well", "hex", "pick",
        "logoRow", "bannerRow", "nameRow", "alignRow", "linkFields", "logo", "letters", "banner", "logoInput", "bannerInput"]
    static values = { url: String, preview: String }

    connect() {
        this.seen = "computer"
        this.sync()
        this.last = this.snapshot()
    }

    disconnect() {
        clearTimeout(this.timer)
    }

    // Any change in the form. Typing and dragging a color wait for a pause;
    // a choice saves at once.
    changed(event) {
        const field = event.target
        if (field.dataset.hexFor !== undefined && !this.fromHex(field)) return
        if (field.type === "color") this.fromWell(field)
        this.sync()
        const typed = ["text", "url", "color"].includes(field.type)
        this.schedule(event.type === "input" && typed ? 500 : 0)
    }

    // Enter in a field saves; the page never reloads.
    submit(event) {
        event.preventDefault()
        this.schedule(0)
    }

    schedule(wait) {
        clearTimeout(this.timer)
        this.timer = setTimeout(() => this.save(), wait)
    }

    async save() {
        if (this.saving) {
            this.again = true
            return
        }
        const snapshot = this.snapshot()
        if (snapshot === this.last && !this.pictureChosen()) return

        this.saving = true
        this.say("Saving…")
        try {
            const token = document.querySelector('meta[name="csrf-token"]')?.content
            const response = await fetch(this.urlValue, {
                method: "PATCH", body: new FormData(this.formTarget), credentials: "same-origin",
                headers: { Accept: "application/json", "X-CSRF-Token": token || "" }
            })
            const answer = await response.json()
            if (!response.ok || !answer.saved) throw new Error(answer.error || "")
            this.last = snapshot
            this.complain(null)
            this.drawCheck(answer.check || [])
            this.drawPictures(answer)
            this.say("Saved")
            this.redraw()
        } catch (error) {
            this.say("Not saved")
            this.complain(error.message || "That did not save. Check your connection, and change it again.")
        } finally {
            this.clearPictures()
            this.saving = false
            if (this.again) {
                this.again = false
                this.save()
            }
        }
    }

    // Computer, Phone, or Dark: the same email, seen another way.
    view(event) {
        event.preventDefault()
        const wanted = event.currentTarget.dataset.view
        const wasDark = this.seen === "dark"
        this.seen = wanted
        this.viewTargets.forEach((link) => {
            const on = link.dataset.view === wanted
            link.classList.toggle("bg-pink-500", on)
            link.classList.toggle("text-white", on)
            link.classList.toggle("bg-gray-100", !on)
            link.classList.toggle("text-gray-700", !on)
            link.classList.toggle("hover:bg-gray-200", !on)
        })
        this.frameTarget.style.maxWidth = wanted === "phone" ? "390px" : ""
        this.stageTarget.classList.toggle("bg-gray-900", wanted === "dark")
        this.stageTarget.classList.toggle("bg-gray-100", wanted !== "dark")
        if (this.hasDarkNoteTarget) this.darkNoteTarget.classList.toggle("hidden", wanted !== "dark")
        if (wasDark !== (wanted === "dark")) this.redraw()
    }

    // One of the quick picks under "Buttons and lines".
    pick(event) {
        event.preventDefault()
        this.setColor("accent", event.currentTarget.dataset.color)
        this.sync()
        this.schedule(0)
    }

    // "Take them from your ticket page": its button color and background.
    ticketColors(event) {
        event.preventDefault()
        this.setColor("accent", event.currentTarget.dataset.accent)
        this.setColor("page", event.currentTarget.dataset.page)
        this.sync()
        this.schedule(0)
    }

    chooseLogo(event) {
        event.preventDefault()
        this.logoInputTarget.click()
    }

    chooseBanner(event) {
        event.preventDefault()
        this.bannerInputTarget.click()
    }

    // --- the pieces ---

    setColor(key, value) {
        const well = this.wellTargets.find((input) => input.dataset.key === key)
        const hex = this.hexTargets.find((input) => input.dataset.hexFor === key)
        if (well) well.value = value
        if (hex) hex.value = value.toUpperCase()
    }

    fromWell(well) {
        const hex = this.hexTargets.find((input) => input.dataset.hexFor === well.dataset.key)
        if (hex) hex.value = well.value.toUpperCase()
    }

    // A typed color counts once it is a whole one ("BE123C" or "#be123c").
    fromHex(input) {
        let value = input.value.trim().toLowerCase()
        if (/^[0-9a-f]{6}$/.test(value)) value = `#${value}`
        if (!/^#[0-9a-f]{6}$/.test(value)) return false

        const well = this.wellTargets.find((field) => field.dataset.key === input.dataset.hexFor)
        if (well) well.value = value
        return true
    }

    // Which rows show for what is chosen, and which quick pick is ringed.
    sync() {
        const top = this.formTarget.querySelector('input[name="organization[email_header_style]"]:checked')?.value || "logo"
        this.show(this.logoRowTargets, top === "logo")
        this.show(this.bannerRowTargets, top === "banner")
        this.show(this.nameRowTargets, top === "name")
        this.show(this.alignRowTargets, top !== "banner")
        const links = this.formTarget.querySelector('input[type="checkbox"][name="organization[email_footer_links]"]')
        this.show(this.linkFieldsTargets, !links || links.checked)
        const accent = this.wellTargets.find((input) => input.dataset.key === "accent")?.value.toLowerCase()
        this.pickTargets.forEach((button) => {
            const on = button.dataset.color === accent
            button.classList.toggle("ring-2", on)
            button.classList.toggle("ring-gray-900", on)
        })
    }

    show(elements, on) {
        elements.forEach((element) => element.classList.toggle("hidden", !on))
    }

    // What the form holds, without its pictures.
    snapshot() {
        const fields = [...new FormData(this.formTarget)].filter(([, value]) => typeof value === "string")
        return new URLSearchParams(fields).toString()
    }

    pictureChosen() {
        return [this.logoInputTarget, this.bannerInputTarget].some((input) => input.files.length > 0)
    }

    clearPictures() {
        this.logoInputTarget.value = ""
        this.bannerInputTarget.value = ""
    }

    drawPictures(answer) {
        if (answer.logo && this.hasLogoTarget) {
            this.logoTarget.src = answer.logo
            this.logoTarget.classList.remove("hidden")
            if (this.hasLettersTarget) this.lettersTarget.classList.add("hidden")
        }
        if (answer.banner && this.hasBannerTarget) {
            this.bannerTarget.src = answer.banner
            this.bannerTarget.classList.remove("hidden")
        }
    }

    // The color check speaks only when there is something to read.
    drawCheck(sentences) {
        if (!this.hasCheckTarget) return

        this.checkTarget.querySelector("[data-words]").textContent = sentences.join(" ")
        this.checkTarget.classList.toggle("hidden", sentences.length === 0)
    }

    complain(words) {
        if (!this.hasErrorTarget) return

        this.errorTarget.textContent = words || ""
        this.errorTarget.classList.toggle("hidden", !words)
    }

    say(words) {
        this.savedTargets.forEach((element) => { element.textContent = words })
    }

    redraw() {
        const url = new URL(this.previewValue, window.location.href)
        if (this.seen === "dark") url.searchParams.set("dark", "1")
        url.searchParams.set("t", Date.now())
        this.frameTarget.src = url.toString()
    }
}
