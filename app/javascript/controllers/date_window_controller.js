import { Controller } from "@hotwired/stimulus"

// A sign-up's dates, a few at a time (1.5.3). The page draws every date and
// shows a window of them; Earlier and Later widen the window by a step at
// either end, in the page. The Today line shows when the dates on both
// sides of it do.
export default class extends Controller {
    static targets = ["row", "earlier", "later", "today"]
    static values = { start: Number, end: Number, step: { type: Number, default: 4 } }

    earlier() {
        this.startValue = Math.max(0, this.startValue - this.stepValue)
        this.draw()
    }

    later() {
        this.endValue = Math.min(this.rowTargets.length - 1, this.endValue + this.stepValue)
        this.draw()
    }

    draw() {
        const shown = (i) => i >= this.startValue && i <= this.endValue
        this.rowTargets.forEach((row) => { row.hidden = !shown(Number(row.dataset.index)) })
        this.todayTargets.forEach((line) => {
            const i = Number(line.dataset.index)
            line.hidden = !(shown(i) && shown(i - 1))
        })
        if (this.hasEarlierTarget) this.earlierTarget.hidden = this.startValue <= 0
        if (this.hasLaterTarget) this.laterTarget.hidden = this.endValue >= this.rowTargets.length - 1
    }
}
