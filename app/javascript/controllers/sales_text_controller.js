import { Controller } from "@hotwired/stimulus"

// Sales, Emails, Texts: the finished email beside the text as it's written,
// the buttons that put a fill-in where the cursor is, and a test to
// yourself.
export default class extends Controller {
  static targets = ["form", "field", "body", "preview", "told", "testButton"]
  static values = { previewUrl: String, testUrl: String }

  connect() {
    this.last = this.bodyTarget
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  use(event) {
    this.last = event.currentTarget
  }

  changed() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.look(), 300)
  }

  // The text is a rich text editor (every text but the footer); the subject
  // and the footer are plain fields.
  fillIn(event) {
    const field = this.last
    const words = event.currentTarget.dataset.fillIn
    if (field.editor) field.editor.insertString(words)
    else field.setRangeText(words, field.selectionStart, field.selectionEnd, "end")
    field.focus()
    this.changed()
  }

  async look() {
    const turn = (this.turn = (this.turn || 0) + 1)
    const response = await this.post(this.previewUrlValue)
    if (response.ok && turn === this.turn) this.previewTarget.innerHTML = await response.text()
  }

  async test() {
    this.testButtonTarget.disabled = true
    this.toldTarget.textContent = "Sending…"
    try {
      const response = await this.post(this.testUrlValue)
      this.toldTarget.textContent = (await response.json()).words
    } catch {
      this.toldTarget.textContent = "The test could not be sent. Try again."
    } finally {
      this.testButtonTarget.disabled = false
    }
  }

  // The form's own token is for saving it (a PATCH), so the page's is sent.
  post(url) {
    const data = new FormData()
    this.fieldTargets.forEach(field => data.append(field.name, field.value))
    return fetch(url, { method: "POST", body: data, headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "" } })
  }
}
