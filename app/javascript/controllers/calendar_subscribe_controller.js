import { Controller } from "@hotwired/stimulus"

// "Add to my calendar" is a webcal: link, and a webcal: link only does
// something on a device that has a calendar app set to open one. A Mac whose
// calendar links go to Chrome, with no calendar chosen in Chrome, does
// nothing at all (Tim, 2026-12-10: "Nothing happens when I click add to my
// calendar"). When an app takes the link the page loses the front; when the
// page is still in front a moment after the click, the note saying what to
// do with the link instead is shown.
//   <div data-controller="calendar-subscribe">
//     <a href="webcal://…" data-action="click->calendar-subscribe#opened">Add to my calendar</a>
//     <p class="hidden" data-calendar-subscribe-target="note">If nothing opened, …</p>
//   </div>
export default class extends Controller {
  static targets = [ "note" ]
  static values = { wait: { type: Number, default: 1500 } }

  disconnect() {
    this.stopWatching()
  }

  opened() {
    this.stopWatching()
    this.left = false
    this.leave = () => { this.left = true }
    window.addEventListener("blur", this.leave)
    document.addEventListener("visibilitychange", this.leave)
    this.timer = setTimeout(() => {
      const left = this.left
      this.stopWatching()
      if (!left) this.noteTarget.classList.remove("hidden")
    }, this.waitValue)
  }

  stopWatching() {
    clearTimeout(this.timer)
    if (!this.leave) return
    window.removeEventListener("blur", this.leave)
    document.removeEventListener("visibilitychange", this.leave)
    this.leave = null
  }
}
