import { Controller } from "@hotwired/stimulus"

// A ticket set's page (manage/ticket_sets/_form): the room's seats counted
// beside the ticket type rows as they are typed. Reads the rows of the
// Tickets form (manage/ticketing/tier_row: name, price, seats; a bundle has
// no seats of its own) and the room select, and redraws the bar, the list,
// and the full-house figure the server drew first.
export default class extends Controller {
    static targets = ["room", "tally", "roomName", "roomSeats"]
    static values = { colors: Array }

    connect() {
        this.redraw = this.redraw.bind(this)
        this.element.addEventListener("input", this.redraw)
        this.element.addEventListener("change", this.redraw)
        this.element.addEventListener("click", () => setTimeout(this.redraw, 0))
    }

    disconnect() {
        this.element.removeEventListener("input", this.redraw)
        this.element.removeEventListener("change", this.redraw)
    }

    rows() {
        const rows = []
        this.element.querySelectorAll("[data-position]").forEach(row => {
            if (row.closest("template")) return
            const field = key => row.querySelector(`[name$="[${key}]"]`)
            const gone = field("_destroy")
            if ((gone && gone.value === "1") || row.hidden) return
            const name = field("name") ? field("name").value.trim() : ""
            if (!name) return
            const priceText = field("price") ? field("price").value.replace(/[$,]/g, "").trim() : ""
            rows.push({
                name,
                bundle: !!field("admits"),
                seats: field("quantity") && field("quantity").value ? parseInt(field("quantity").value, 10) : null,
                price: priceText === "" || isNaN(Number(priceText)) ? null : Math.round(Number(priceText) * 100),
            })
        })
        return rows
    }

    redraw() {
        if (!this.hasTallyTarget) return
        const option = this.hasRoomTarget ? this.roomTarget.selectedOptions[0] : null
        const capacity = option && option.dataset.capacity ? parseInt(option.dataset.capacity, 10) : 0
        if (this.hasRoomNameTarget) this.roomNameTarget.textContent = option && option.value ? option.dataset.name : "Seats in this set"
        if (this.hasRoomSeatsTarget) this.roomSeatsTarget.textContent = capacity > 0 ? `${capacity.toLocaleString()} ${capacity === 1 ? "seat" : "seats"}` : (option && option.value ? "" : "For any room")

        const plain = this.rows().filter(row => !row.bundle)
        if (plain.length === 0) {
            this.tallyTarget.innerHTML = `<p class="text-sm text-gray-500">Add a ticket type and its seats are counted here.</p>`
            return
        }
        const open = plain.some(row => !row.seats)
        const seats = open ? null : plain.reduce((sum, row) => sum + row.seats, 0)
        const whole = Math.max(seats || 0, capacity)
        const money = cents => "$" + (cents / 100).toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })
        const color = i => this.colorsValue[i % this.colorsValue.length]

        let html = ""
        if (seats && whole > 0) {
            html += `<div class="flex h-7 rounded-lg overflow-hidden border border-gray-200 bg-gray-50">`
            plain.forEach((row, i) => {
                html += `<div class="flex items-center justify-center min-w-0 px-1 text-[11px] font-semibold text-white" style="width:${(row.seats * 100 / whole).toFixed(2)}%;background:${color(i)}">${row.seats}</div>`
            })
            if (whole > seats) html += `<div class="flex-1" style="background:repeating-linear-gradient(45deg,#f3f4f6,#f3f4f6 4px,#e5e7eb 4px,#e5e7eb 8px)"></div>`
            html += `</div>`
        }
        html += `<ul class="mt-3 space-y-1.5 text-sm">`
        plain.forEach((row, i) => {
            html += `<li class="flex items-center gap-2"><span class="w-2 h-2 rounded-full flex-none" style="background:${color(i)}"></span><span class="min-w-0 flex-1 font-medium text-gray-900 truncate">${this.escape(row.name)}</span><span class="flex-none tabular-nums text-gray-900">${row.seats ? `${row.seats.toLocaleString()} ${row.seats === 1 ? "seat" : "seats"}` : "no limit"}</span></li>`
        })
        if (seats && capacity > seats) {
            html += `<li class="flex items-center gap-2 text-gray-500"><span class="w-2 h-2 rounded-full flex-none bg-gray-200"></span><span class="min-w-0 flex-1">Not in this set</span><span class="flex-none tabular-nums">${(capacity - seats).toLocaleString()} ${capacity - seats === 1 ? "seat" : "seats"}</span></li>`
        }
        html += `</ul>`
        if (seats && plain.every(row => row.price !== null)) {
            const total = plain.reduce((sum, row) => sum + row.seats * row.price, 0)
            html += `<div class="mt-3 pt-3 border-t border-gray-100"><div class="flex items-baseline justify-between gap-2 text-sm"><span class="text-gray-600">A full house at these prices</span><span class="font-semibold text-gray-900 tabular-nums">${money(total)}</span></div><p class="mt-1 text-xs text-gray-500">${this.sentence(plain.map(row => `${row.seats.toLocaleString()} at ${money(row.price)}`))}, before fees and tax.</p></div>`
        }
        this.tallyTarget.innerHTML = html
    }

    // "a", "a and b", "a, b, and c".
    sentence(parts) {
        if (parts.length < 3) return parts.join(" and ")
        return `${parts.slice(0, -1).join(", ")}, and ${parts[parts.length - 1]}`
    }

    escape(text) {
        const div = document.createElement("div")
        div.textContent = text
        return div.innerHTML
    }
}
