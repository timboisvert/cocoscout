import { Controller } from "@hotwired/stimulus"

// A price that ends a number of days before a run's first session: as the
// number is typed, says which day that is for each run. The runs come from
// the page ([{ name: "the run starting January 17, 2027", day: "2027-01-17" }];
// a blank name reads "For this run"). The server draws the same lines for
// the saved number, so the page is right before this connects.
export default class extends Controller {
    static targets = ["days", "lands"]
    static values = { runs: Array }

    connect() {
        this.show()
    }

    show() {
        if (!this.hasLandsTarget || !this.hasDaysTarget) return

        const days = parseInt(this.daysTarget.value, 10)
        if (Number.isNaN(days) || days < 0) {
            this.landsTarget.replaceChildren()
            return
        }
        const lines = this.runsValue.map((run) => {
            const line = document.createElement("span")
            line.className = "block"
            const who = run.name ? `For ${run.name}` : "For this run"
            line.textContent = `${who}, that is ${this.dayWords(run.day, days)}.`
            return line
        })
        this.landsTarget.replaceChildren(...lines)
    }

    // "Sunday, January 3", with the year when it is not this year.
    dayWords(first, days) {
        const [year, month, day] = first.split("-").map(Number)
        const last = new Date(Date.UTC(year, month - 1, day - days))
        const format = { weekday: "long", month: "long", day: "numeric", timeZone: "UTC" }
        if (last.getUTCFullYear() !== new Date().getFullYear()) format.year = "numeric"
        return last.toLocaleDateString("en-US", format)
    }
}
