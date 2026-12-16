import { Controller } from "@hotwired/stimulus"

// Sales, Today's emails: the sentence about a lead shows in the email as
// it's written.
export default class extends Controller {
  static targets = ["input", "words"]

  connect() {
    this.show()
  }

  show() {
    const sentence = this.inputTarget.value.trim().replace(/\s+/g, " ")
    this.wordsTargets.forEach(words => { words.textContent = sentence || "Your sentence goes here." })
  }
}
