import { Controller } from "@hotwired/stimulus"

// The reel on a performer's page. Until someone presses play the page shows
// only the video's picture, so it loads no player it doesn't need. Pressing
// play puts the player where the picture was; pressing a clip plays that one
// in the same place. The visitor never leaves the page.
export default class extends Controller {
  static targets = ["stage", "title", "site", "clip"]
  static values = { src: String, name: String, allow: String }

  play() {
    if (!this.srcValue) return

    const frame = document.createElement("iframe")
    frame.src = this.srcValue
    frame.title = this.nameValue
    frame.allow = this.allowValue
    frame.allowFullscreen = true
    frame.className = "absolute inset-0 w-full h-full border-0"
    this.stageTarget.replaceChildren(frame)
  }

  choose(event) {
    const clip = event.currentTarget
    this.srcValue = clip.dataset.src
    this.nameValue = clip.dataset.name
    if (this.hasTitleTarget) this.titleTarget.textContent = clip.dataset.name
    if (this.hasSiteTarget) this.siteTarget.textContent = clip.dataset.site
    this.clipTargets.forEach((other) => {
      const current = other === clip
      other.setAttribute("aria-pressed", current ? "true" : "false")
      other.classList.toggle("ring-2", current)
      other.classList.toggle("ring-pink-500", current)
    })
    this.play()
    this.stageTarget.scrollIntoView({ block: "nearest", behavior: "smooth" })
  }
}
