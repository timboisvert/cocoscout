import { Controller } from "@hotwired/stimulus"

// The reel on a performer's page. Until someone presses play the page shows
// only the video's picture, so it loads no player it doesn't need. Pressing
// play puts the player where the picture was; pressing a clip plays that one
// in the same place, and the clip that was there takes its place in the list. When a video ends, the next clip is offered where the
// player was. The visitor never leaves the page.
const YOUTUBE = "https://www.youtube.com"
const VIMEO = "https://player.vimeo.com"

export default class extends Controller {
  static targets = ["stage", "title", "site", "clip", "next", "clips", "more"]
  static values = { src: String, name: String, allow: String, tall: Boolean }

  connect() {
    this.current = 0
    this.heard = this.hear.bind(this)
    window.addEventListener("message", this.heard)
  }

  disconnect() {
    window.removeEventListener("message", this.heard)
    clearInterval(this.asking)
  }

  play() {
    if (!this.srcValue) return

    const frame = document.createElement("iframe")
    frame.src = this.srcValue
    frame.title = this.nameValue
    frame.allow = this.allowValue
    frame.allowFullscreen = true
    frame.className = "absolute inset-0 w-full h-full border-0"
    frame.addEventListener("load", () => this.listenTo(frame))
    this.frame = frame
    this.stageTarget.dataset.tall = this.tallValue
    this.stageTarget.replaceChildren(frame)
  }

  choose(event) {
    this.show(this.clipTargets.indexOf(event.currentTarget))
  }

  // Where the other clips are put away behind "2 more clips": show them, or put them away again.
  toggleClips() {
    if (!this.hasClipsTarget) return

    const hidden = this.clipsTarget.classList.toggle("hidden")
    if (this.hasMoreTarget) this.moreTarget.setAttribute("aria-expanded", hidden ? "false" : "true")
  }

  playNext() {
    this.show(this.current + 1)
  }

  show(index) {
    const clip = this.clipTargets[index]
    if (!clip) return

    this.current = index
    this.srcValue = clip.dataset.src
    this.nameValue = clip.dataset.name
    this.tallValue = clip.dataset.tall === "true"
    if (this.hasTitleTarget) this.titleTarget.textContent = clip.dataset.name
    if (this.hasSiteTarget) this.siteTarget.textContent = clip.dataset.site
    // The clip in the player is not in the list of clips; the one it replaced is again.
    const hadFocus = clip.contains(document.activeElement)
    this.clipTargets.forEach((other) => other.classList.toggle("hidden", other === clip))
    if (hadFocus) this.stageTarget.focus?.()
    this.play()
    this.stageTarget.scrollIntoView({ block: "nearest", behavior: "smooth" })
  }

  // YouTube tells a page what its player is doing only once the page says it
  // is listening, and the player may not be ready to hear that when its frame
  // loads: so say it until the player answers. Vimeo speaks first (see hear).
  listenTo(frame) {
    clearInterval(this.asking)
    if (!frame.src.startsWith(`${YOUTUBE}/`)) return

    let tries = 0
    const say = () => {
      if (this.frame !== frame || !frame.contentWindow || this.answered === frame || ++tries > 40) return clearInterval(this.asking)
      frame.contentWindow.postMessage(JSON.stringify({ event: "listening", id: "reel", channel: "widget" }), YOUTUBE)
      frame.contentWindow.postMessage(JSON.stringify({ event: "command", func: "addEventListener", args: ["onStateChange"], id: "reel", channel: "widget" }), YOUTUBE)
    }
    this.asking = setInterval(say, 250)
    say()
  }

  hear(event) {
    if (!this.frame || event.source !== this.frame.contentWindow) return

    let message = event.data
    if (typeof message === "string") {
      try { message = JSON.parse(message) } catch { return }
    }
    if (!message || typeof message !== "object") return

    if (event.origin === YOUTUBE) {
      this.answered = this.frame
      const state = message.event === "onStateChange" ? message.info : message.info?.playerState
      if (state === 0) this.ended()
    } else if (event.origin === VIMEO) {
      if (message.event === "ready") {
        this.frame.contentWindow.postMessage(JSON.stringify({ method: "addEventListener", value: "ended" }), VIMEO)
      }
      if (message.event === "ended") this.ended()
    }
  }

  // The video finished. With another clip after it, offer that one where the
  // player was; with none, the site's own end screen stays.
  ended() {
    const next = this.clipTargets[this.current + 1]
    if (!next || !this.hasNextTarget || this.stageTarget.querySelector("[data-reel-next]")) return

    const offer = this.nextTarget.content.cloneNode(true)
    offer.querySelector("[data-reel-next-title]").textContent = next.dataset.name
    this.frame = null
    this.stageTarget.replaceChildren(offer)
  }
}
