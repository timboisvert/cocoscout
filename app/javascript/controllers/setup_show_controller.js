import { Controller } from "@hotwired/stimulus"

// The dates of the first show, read back in one sentence as they're entered
// (FirstSetup#schedule_words says the same on the pages after).
export default class extends Controller {
    static targets = ["repeats", "first", "firstLabel", "last", "lastField", "time", "summary", "words"]
    static values = { zone: String, venue: String }

    connect() { this.update() }

    venueChosen({ detail }) {
        this.venueValue = detail.name
        this.zoneValue = detail.time_zone_words
        this.update()
    }

    venueCleared() {
        this.venueValue = ""
        this.update()
    }

    update() {
        const weekly = this.repeatsTargets.find((one) => one.checked)?.value !== "once"
        this.lastFieldTarget.classList.toggle("hidden", !weekly)
        this.firstLabelTarget.textContent = weekly ? "First date" : "Date"
        if (this.firstTarget.value) this.lastTarget.min = this.firstTarget.value
        const words = this.sentence(weekly)
        this.wordsTarget.textContent = words
        this.summaryTarget.classList.toggle("hidden", !words)
    }

    sentence(weekly) {
        const first = this.date(this.firstTarget.value)
        const [hour, minute] = this.timeTarget.value.split(":").map(Number)
        if (!first || Number.isNaN(hour) || Number.isNaN(minute)) return ""
        const time = `${hour % 12 || 12}:${String(minute).padStart(2, "0")} ${hour < 12 ? "AM" : "PM"} ${this.zoneValue}`
        const where = this.venueValue ? `, at ${this.venueValue}` : ""
        if (!weekly) return `${this.say(first, { weekday: "long", year: "numeric" })}, at ${time}${where}.`

        const end = this.date(this.lastTarget.value)
        if (!end || end < first) return ""
        // The last of these weekdays on or before the date entered.
        const last = new Date(end)
        while (last.getDay() !== first.getDay()) last.setDate(last.getDate() - 1)
        if (last <= first) return `${this.say(first, { weekday: "long", year: "numeric" })}, at ${time}${where}.`
        const from = this.say(first, first.getFullYear() === last.getFullYear() ? {} : { year: "numeric" })
        return `Every ${first.toLocaleDateString("en-US", { weekday: "long" })} at ${time}, from ${from} to ${this.say(last, { year: "numeric" })}${where}.`
    }

    say(date, more) { return date.toLocaleDateString("en-US", { month: "long", day: "numeric", ...more }) }

    date(text) {
        const [year, month, day] = text.split("-").map(Number)
        return year > 2000 && month && day ? new Date(year, month - 1, day) : null
    }
}
