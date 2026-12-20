import { Controller } from "@hotwired/stimulus"

// Choosing a spot on a sign-up (1.5.3, Tim's drawing P-signup): choosing a
// spot holds it while they finish the form (when the form holds spots),
// says so over the button with the time left, and names the spot on the
// button. Spots someone else is holding are shown as taken until they let
// go. Nothing here is needed to sign up: the page posts as a plain form.
export default class extends Controller {
  static targets = ["spot", "row", "rowWords", "note", "button"]

  static values = {
    locking: Boolean,
    lockUrl: String,
    unlockUrl: String,
    beaconUrl: String,
    locksUrl: String,
    date: String,
    verb: { type: String, default: "Sign up for" },
    pollInterval: { type: Number, default: 10000 }
  }

  connect() {
    this.heldId = null
    this.expiresAt = null
    this.submitting = false
    this.onUnload = () => this.releaseOnLeave()
    this.onSubmit = () => { this.submitting = true }
    window.addEventListener("pagehide", this.onUnload)
    this.element.addEventListener("submit", this.onSubmit)
    this.wide = window.matchMedia("(min-width: 640px)")
    if (this.hasButtonTarget) this.plainLabel()

    if (this.lockingValue && this.hasSpotTarget) {
      this.poll = setInterval(() => this.refreshLocks(), this.pollIntervalValue)
      this.refreshLocks()
    }
    const chosen = this.spotTargets.find((input) => input.checked)
    if (chosen) this.choose({ target: chosen })
  }

  disconnect() {
    clearInterval(this.poll)
    clearInterval(this.tick)
    window.removeEventListener("pagehide", this.onUnload)
    this.element.removeEventListener("submit", this.onSubmit)
  }

  async choose(event) {
    const input = event.target
    const name = input.dataset.spotName
    this.label(name)

    if (!this.lockingValue) {
      const spot = /^\d+$/.test(name) ? `Spot ${name}` : name
      this.say(this.wide.matches ? "" : [spot, this.dateValue].filter(Boolean).join(" · "))
      return
    }

    if (this.heldId && this.heldId !== input.value) this.release(this.heldId)
    if (this.heldId === input.value) return

    this.say(`Holding ${this.lower(name)} for you…`)
    const result = await this.request("POST", this.lockUrlValue.replace(":slot_id", input.value))
    if (!input.checked) return

    if (result && result.success) {
      this.heldId = input.value
      this.expiresAt = Date.now() + (result.expires_in || 30) * 1000
      this.heldName = name
      clearInterval(this.tick)
      this.tick = setInterval(() => this.countdown(), 1000)
      this.countdown()
    } else {
      input.checked = false
      this.markTaken(input.value, true)
      this.label(null)
      this.say(`Someone else is choosing ${this.lower(name)}. Please choose another spot.`)
    }
  }

  countdown() {
    const left = Math.max(0, Math.round((this.expiresAt - Date.now()) / 1000))
    const clock = `${Math.floor(left / 60)}:${String(left % 60).padStart(2, "0")}`
    if (left <= 0) {
      clearInterval(this.tick)
      const input = this.spotTargets.find((i) => i.value === this.heldId)
      if (input) input.checked = false
      this.release(this.heldId)
      this.heldId = null
      this.label(null)
      this.say(`Your hold on ${this.lower(this.heldName)} ran out. Choose a spot again.`)
      return
    }
    // Pink and bold while it counts, so a 30-second hold is hard to miss.
    const spot = /^\d+$/.test(this.heldName) ? `Spot ${this.heldName}` : this.heldName
    this.say(`${spot} is held for you for ${clock}`, true)
  }

  async refreshLocks() {
    const result = await this.request("GET", this.locksUrlValue)
    if (!result || !result.locks) return
    this.spotTargets.forEach((input) => {
      const lock = result.locks[input.value]
      this.markTaken(input.value, !!(lock && lock.locked && !lock.locked_by_me))
    })
  }

  markTaken(id, taken) {
    const input = this.spotTargets.find((i) => i.value === id)
    if (!input || input.checked) return
    input.disabled = taken
    const row = input.closest("[data-slot-id]")
    const words = row && row.querySelector("[data-spot-choice-target='rowWords']")
    if (!words) return
    if (taken && !words.dataset.openWords) words.dataset.openWords = words.textContent
    words.textContent = taken ? "Someone else is choosing this one" : (words.dataset.openWords || words.textContent)
  }

  label(name) {
    if (!this.hasButtonTarget) return
    this.buttonTarget.textContent = name && this.wide.matches ? `${this.verbValue} ${this.lower(name)}` : this.plainLabel()
  }

  plainLabel() {
    this.buttonTarget.dataset.plain ||= this.buttonTarget.textContent.trim()
    return this.buttonTarget.dataset.plain
  }

  say(words, counting = false) {
    if (!this.hasNoteTarget) return
    this.noteTarget.textContent = words
    this.noteTarget.classList.toggle("hidden", !words)
    this.noteTarget.classList.toggle("text-pink-600", counting)
    this.noteTarget.classList.toggle("font-semibold", counting)
    this.noteTarget.classList.toggle("text-gray-600", !counting)
  }

  // A spot that is only a number reads "spot 2", never a bare "2".
  lower(name) {
    return (name || "").replace(/^Spot /, "spot ").replace(/^(\d+)$/, "spot $1")
  }

  release(id) {
    if (!id) return
    this.request("DELETE", this.unlockUrlValue.replace(":slot_id", id))
  }

  releaseOnLeave() {
    if (this.submitting || !this.heldId || !navigator.sendBeacon) return
    const body = new FormData()
    body.append("authenticity_token", this.token())
    navigator.sendBeacon(this.beaconUrlValue.replace(":slot_id", this.heldId), body)
  }

  async request(method, url) {
    try {
      const response = await fetch(url, {
        method,
        headers: { "X-CSRF-Token": this.token(), Accept: "application/json" },
        credentials: "same-origin"
      })
      return await response.json()
    } catch (_error) {
      return null
    }
  }

  token() {
    return document.querySelector("meta[name='csrf-token']")?.content || ""
  }
}
