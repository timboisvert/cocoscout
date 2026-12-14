import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// The videos on a profile, in the editor. A video is a link: paste one and
// its own site is asked what it is (its name, picture, and length), so the
// performer sees it is the right video before adding it. Every change is
// saved by sending the section's form, and the section comes back redrawn.
export default class extends Controller {
  static targets = ["list", "row", "link", "problem", "found", "foundPicture", "foundHeading", "foundTitle", "foundSite", "foundNote", "name"]
  static values = { detailsUrl: String, scope: String }

  get form() { return this.element.querySelector("form") }

  // The pasted text isn't in the field until after the paste event.
  pasted() { setTimeout(() => this.find(), 0) }

  async find(event) {
    if (event) event.preventDefault()
    const url = this.linkTarget.value.trim()
    if (!url) return

    this.say("")
    this.foundTarget.classList.add("hidden")
    const asked = this.asking = url
    let details = null
    try {
      const response = await fetch(this.detailsUrlValue, {
        method: "POST",
        headers: { "Content-Type": "application/json", "Accept": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" },
        body: JSON.stringify({ url })
      })
      if (response.ok) details = await response.json()
    } catch { details = null }
    if (this.asking !== asked) return

    // We couldn't ask (no connection, or too many links at once): the video
    // can still be added, and its site is asked again later.
    if (!details) details = { ok: true, title: "", site: "", note: "" }
    if (!details.ok) return this.say(details.problem)

    this.foundUrl = url
    this.foundHeadingTarget.textContent = details.title ? "We found it" : "Ready to add"
    this.foundTitleTarget.textContent = details.title || ""
    this.foundSiteTarget.textContent = [details.site, details.length].filter(Boolean).join(" · ")
    this.foundNoteTarget.textContent = details.note || ""
    this.foundNoteTarget.classList.toggle("hidden", !details.note)
    if (details.poster_url) this.foundPictureTarget.src = details.poster_url
    this.foundPictureTarget.classList.toggle("hidden", !details.poster_url)
    this.nameTarget.value = details.title || ""
    this.foundTarget.classList.remove("hidden")
    this.nameTarget.focus()
  }

  add(event) {
    if (event) event.preventDefault()
    if (!this.foundUrl) return

    const key = Date.now()
    const fields = { title: this.nameTarget.value.trim(), url: this.foundUrl, position: this.rowTargets.length }
    Object.entries(fields).forEach(([field, value]) => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = `${this.scopeValue}[profile_videos_attributes][${key}][${field}]`
      input.value = value
      this.form.appendChild(input)
    })
    this.foundUrl = null
    this.form.requestSubmit()
  }

  cancel() {
    this.foundUrl = null
    this.linkTarget.value = ""
    this.foundTarget.classList.add("hidden")
    this.say("")
    this.linkTarget.focus()
  }

  editName(event) {
    const row = event.currentTarget.closest("[data-profile-videos-target='row']")
    this.naming(row, true)
    row.querySelector("[data-name-edit] input").focus()
  }

  cancelName(event) {
    this.naming(event.currentTarget.closest("[data-profile-videos-target='row']"), false)
  }

  saveName(event) {
    if (event) event.preventDefault()
    const row = event.currentTarget.closest("[data-profile-videos-target='row']")
    row.querySelector("[data-field='title']").value = row.querySelector("[data-name-edit] input").value.trim()
    this.form.requestSubmit()
  }

  moveUp(event) { this.move(event.currentTarget.closest("[data-profile-videos-target='row']"), -1) }
  moveDown(event) { this.move(event.currentTarget.closest("[data-profile-videos-target='row']"), 1) }

  async remove(event) {
    event.preventDefault()
    const row = event.currentTarget.closest("[data-profile-videos-target='row']")
    if (!(await confirmDialog({ title: "Remove this video?", message: "It comes off your page. The video itself stays where you posted it.", confirmText: "Remove" }))) return

    row.querySelector(".destroy-field").value = "1"
    row.classList.add("hidden")
    this.form.requestSubmit()
  }

  // private

  move(row, by) {
    const rows = this.rowTargets
    const to = rows.indexOf(row) + by
    if (to < 0 || to >= rows.length) return

    if (by < 0) rows[to].before(row)
    else rows[to].after(row)
    this.rowTargets.forEach((each, index) => { each.querySelector("[data-field='position']").value = index })
    this.form.requestSubmit()
  }

  naming(row, editing) {
    row.querySelector("[data-name-view]").classList.toggle("hidden", editing)
    row.querySelector("[data-name-edit]").classList.toggle("hidden", !editing)
    row.querySelector("[data-row-actions]").classList.toggle("hidden", editing)
  }

  say(problem) {
    this.problemTarget.textContent = problem || ""
    this.problemTarget.classList.toggle("hidden", !problem)
  }
}
