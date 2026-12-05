import { Controller } from "@hotwired/stimulus"

// The home page headline: "The platform for" and a second line that rolls
// through the phrases, letter by letter (Tim, 2026-12-03). The server renders
// the first phrase as plain text, so the page reads whole without this.
//
//   <div data-controller="headline-wheel"
//        data-headline-wheel-phrases-value='["live entertainment production", ...]'
//        data-headline-wheel-seconds-value="3">
//     <span data-headline-wheel-target="slot" class="headline-wheel">...</span>
//   </div>
//
// The roll never starts for someone who asked their device for reduced
// motion. There is no pause link on the page (Tim, 2026-12-04: "remove the
// pause animation link").
export default class extends Controller {
    static targets = ["slot"]
    static values = { phrases: Array, seconds: { type: Number, default: 3 } }

    connect() {
        this.index = 0
        this.still = window.matchMedia("(prefers-reduced-motion: reduce)").matches
        if (this.still || this.phrasesValue.length < 2) return

        this.start()
    }

    disconnect() {
        this.stop()
    }

    start() {
        this.stop()
        this.timer = setInterval(() => this.roll(), Math.max(1.5, this.secondsValue) * 1000)
    }

    stop() {
        if (this.timer) clearInterval(this.timer)
        this.timer = null
    }

    roll() {
        // A tab in the background isn't watched: stay on the phrase that's up.
        if (document.hidden) return

        const phrases = this.phrasesValue
        const leaving = phrases[this.index]
        this.index = (this.index + 1) % phrases.length
        const arriving = phrases[this.index]

        const out = this.layer(leaving, "headline-wheel-letter-out")
        out.classList.add("headline-wheel-leaving")
        this.slotTarget.replaceChildren(out, this.layer(arriving, "headline-wheel-letter-in"))
    }

    // One phrase as a line of words, each letter its own box so it can roll
    // a beat after the one before it.
    layer(phrase, letterClass) {
        const layer = document.createElement("span")
        layer.className = "headline-wheel-layer"

        const beat = Math.min(24, 380 / phrase.length)
        let position = 0
        phrase.split(" ").forEach((word) => {
            const box = document.createElement("span")
            box.className = "headline-wheel-word"
            for (const letter of word) {
                const span = document.createElement("span")
                span.className = `headline-wheel-letter ${letterClass}`
                span.style.animationDelay = `${Math.round(position * beat)}ms`
                span.textContent = letter
                box.appendChild(span)
                position += 1
            }
            position += 1
            layer.appendChild(box)
        })
        return layer
    }
}
