import { Controller } from "@hotwired/stimulus"

// Share a performer's page: the phone's own share sheet where there is one,
// else the link is copied and the button says so.
export default class extends Controller {
  static targets = ["status"]
  static values = { url: String, title: String }

  async share() {
    if (navigator.share) {
      try {
        await navigator.share({ title: this.titleValue, url: this.urlValue })
      } catch (error) {
        // Closing the share sheet is not an error worth showing.
      }
      return
    }

    try {
      await navigator.clipboard.writeText(this.urlValue)
      this.say("Link copied")
    } catch (error) {
      this.say("Copy failed")
    }
  }

  say(words) {
    if (!this.hasStatusTarget) return

    this.statusTarget.textContent = words
    clearTimeout(this.timer)
    this.timer = setTimeout(() => { this.statusTarget.textContent = "" }, 2500)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
