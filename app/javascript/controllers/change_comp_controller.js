import { Controller } from "@hotwired/stimulus"

// Change this comp (shared/ticketing/change_comp_modal): the tickets a comp
// has, by type, set with a minus and a plus. It says what the change would
// do before it happens: which type runs out of seats (a manager gets a
// switch that adds them, for this comp alone), what goes back on sale, and
// which tickets keep their codes. The confirm button stays off until
// something changed and nothing stands in its way. TicketComps.change!
// checks all of it again on the server.
export default class extends Controller {
  static targets = ["row", "roomBox", "problem", "summary", "lines", "submit", "addSeats", "emailField", "noEmail"]
  static values = {
    guest: String, manager: Boolean, seated: Boolean, roomName: String, roomHolds: String, roomOwn: String,
    roomLeft: String, compsLeft: String, ownLimit: Boolean
  }

  connect() {
    this.fields = Array.from(this.element.querySelectorAll("input[name=name], input[name=email]"))
    this.before = this.fields.map((field) => field.value)
    this.refresh()
  }

  fewer(event) { this.step(event, -1) }
  more(event) { this.step(event, 1) }

  step(event, by) {
    const row = event.currentTarget.closest("[data-change-comp-target=row]")
    const input = row.querySelector("[data-role=input]")
    input.value = Math.max(parseInt(input.value, 10) + by, 0)
    this.refresh()
  }

  addEmail() {
    this.noEmailTarget.classList.add("hidden")
    this.emailFieldTarget.classList.remove("hidden")
    this.emailFieldTarget.querySelector("input").focus()
  }

  refresh() {
    const rows = this.rowTargets.map((el) => this.read(el))
    const had = rows.reduce((sum, row) => sum + row.current, 0)
    const total = rows.reduce((sum, row) => sum + row.count, 0)
    const net = total - had
    const gaining = rows.filter((row) => row.count > row.current)
    const losing = rows.filter((row) => row.count < row.current)
    const moved = gaining.length > 0 || losing.length > 0
    const roomLeft = this.number(this.roomLeftValue)
    const roomShort = roomLeft === null ? 0 : Math.max(net - roomLeft, 0)
    const compsLeft = this.number(this.compsLeftValue)

    let waiting = false
    rows.forEach((row) => {
      this.draw(row, total, roomLeft, net)
      if (row.short > 0 && !row.on) waiting = true
    })
    if (this.hasRoomBoxTarget) {
      const on = this.box(this.roomBoxTarget, roomShort > 0, this.roomWords(roomShort, roomLeft))
      if (roomShort > 0 && !on) waiting = true
    }

    let problem = null
    if (total === 0) problem = "A comp needs at least one ticket. To take them all back, remove this comp."
    else if (compsLeft !== null && net > compsLeft) problem = this.limitWords(compsLeft, net)
    this.problemTarget.textContent = problem || ""
    this.problemTarget.classList.toggle("hidden", !problem)

    const adding = rows.some((row) => row.short > 0) || roomShort > 0
    this.addSeatsTarget.value = adding && !waiting ? "1" : "0"
    this.summarize(rows, moved && !problem, roomShort)
    const edited = moved || this.fields.some((field, i) => field.value !== this.before[i])
    this.submitTarget.disabled = !edited || waiting || !!problem
  }

  read(el) {
    const count = parseInt(el.querySelector("[data-role=input]").value, 10)
    const current = parseInt(el.dataset.current, 10)
    const left = this.number(el.dataset.left)
    const quantity = this.number(el.dataset.quantity)
    // Seats this comp can have without any being added: its own and the free ones.
    const room = left === null ? null : current + left
    const short = !this.seatedValue && quantity !== null && room !== null ? Math.max(count - room, 0) : 0
    const toggle = el.querySelector("[data-role=boxSwitch]")
    return { el, count, current, left, quantity, room, short, name: el.dataset.name, inside: parseInt(el.dataset.inside, 10),
             added: parseInt(el.dataset.added, 10) || 0, on: !!(toggle && toggle.checked) }
  }

  draw(row, total, roomLeft, net) {
    const el = row.el
    el.querySelector("[data-role=count]").textContent = row.count
    el.querySelector("[data-role=was]").classList.toggle("hidden", row.count === row.current)
    el.querySelector("[data-role=minus]").disabled = row.count <= row.inside
    // Only a manager goes past the seats left, and nobody does on a seat chart.
    const stops = this.seatedValue || !this.managerValue
    const full = row.room !== null && row.count >= row.room
    const roomFull = roomLeft !== null && net >= roomLeft
    el.querySelector("[data-role=plus]").disabled = total >= 20 || (stops && (full || roomFull))
    el.querySelector("[data-role=left]").textContent = this.leftWords(row, roomLeft, net)
    const seats = el.querySelector("[data-role=seats]")
    if (seats) seats.classList.toggle("hidden", row.count <= row.current)
    const box = el.querySelector("[data-role=box]")
    if (box) row.on = this.box(box, row.short > 0, this.tierWords(row))
  }

  // Shows or hides a box and writes its words; a hidden one's switch goes off.
  box(el, show, words) {
    const toggle = el.querySelector("[data-role=boxSwitch]")
    el.classList.toggle("hidden", !show)
    if (!show) { toggle.checked = false; return false }
    el.querySelector("[data-role=boxHead]").textContent = words.head
    el.querySelector("[data-role=boxLabel]").textContent = words.label
    el.querySelector("[data-role=boxSub]").textContent = words.sub
    return toggle.checked
  }

  leftWords(row, roomLeft, net) {
    if (row.room === null) return roomLeft !== null && roomLeft - net <= 0 ? "The room is full" : ""
    const left = Math.max(row.room - row.count, 0)
    const word = this.seatedValue ? "free" : "left"
    return left === 0 ? `No seats ${word}` : `${left} ${left === 1 ? "seat" : "seats"} ${word}`
  }

  tierWords(row) {
    const n = row.short
    const head = row.left === 0
      ? `${row.name} has no seats left. ${row.quantity === 1 ? "Its 1 seat is" : `All ${row.quantity} are`} taken.`
      : `${row.name} has only ${row.left} ${row.left === 1 ? "seat" : "seats"} left.`
    return {
      head,
      label: `Add ${n} ${n === 1 ? "seat" : "seats"} to ${row.name} for this comp`,
      sub: `${row.name} goes from ${this.seats(row.quantity)} to ${row.quantity + n}. ${this.newOnes(n, "seat")} the moment you confirm, so ${n === 1 ? "it is" : "they are"} never on sale.`
    }
  }

  roomWords(n, left) {
    const holds = this.number(this.roomHoldsValue)
    const own = this.number(this.roomOwnValue)
    const room = this.roomNameValue
    const who = holds === own ? room : "This date"
    return {
      head: left === 0 ? `${who} holds ${this.people(holds)}, and all ${holds} places are taken.`
                       : `${who} holds ${this.people(holds)}, and only ${left} ${left === 1 ? "place is" : "places are"} left.`,
      label: `Let this date hold ${n} more ${n === 1 ? "person" : "people"}, for this comp`,
      sub: `This date holds ${holds + n}. ${room} stays at ${own} for every other date, and ${this.lower(this.newOnes(n, "place"))}, so ${n === 1 ? "it is" : "they are"} never on sale.`
    }
  }

  summarize(rows, show, roomShort) {
    this.summaryTarget.classList.toggle("hidden", !show)
    if (!show) return

    const guest = this.guestValue
    const lines = []
    const holds = rows.filter((row) => row.count > 0).map((row) => `${row.count} ${row.name} ${row.count === 1 ? "ticket" : "tickets"}`)
    lines.push(`${guest} has ${this.sentence(holds)}.`)

    const had = rows.reduce((sum, row) => sum + row.current, 0)
    const gain = rows.reduce((sum, row) => sum + Math.max(row.count - row.current, 0), 0)
    const loss = rows.reduce((sum, row) => sum + Math.max(row.current - row.count, 0), 0)
    const kept = this.seatedValue ? 0 : Math.min(gain, loss)
    const stopped = loss - kept
    if (kept > 0 && had === 1) {
      lines.push(`The ticket ${guest} already has keeps its QR code and scans as ${rows.find((row) => row.count > row.current).name}.`)
    } else if (kept > 0) {
      lines.push(`${kept} of the tickets ${guest} already has ${kept === 1 ? "changes ticket type and keeps its QR code" : "change ticket type and keep their QR codes"}.`)
    }
    if (stopped > 0) lines.push(`${stopped} ${stopped === 1 ? "ticket stops" : "tickets stop"} working.`)
    if (kept === 0 && stopped === 0) lines.push(had === 1 ? `The ticket ${guest} already has stays as it is.` : `The tickets ${guest} already has stay as they are.`)

    rows.forEach((row) => {
      if (row.short > 0) lines.push(`${row.name} goes from ${this.seats(row.quantity)} to ${row.quantity + row.short}.`)
      else if (row.count > row.current && row.room !== null && !this.seatedValue) {
        const left = row.room - row.count
        lines.push(left === 0 ? `${row.name} has no seats left to sell.` : `${left} ${row.name} ${left === 1 ? "seat is" : "seats are"} left to sell.`)
      } else if (row.count > row.current && this.seatedValue) {
        lines.push(`The new ${row.name} ${row.count - row.current === 1 ? "ticket gets the best seat" : "tickets get the best seats"} free.`)
      }
    })
    if (roomShort > 0) {
      const holds = this.number(this.roomHoldsValue) + roomShort
      lines.push(`This date holds ${this.people(holds)}, ${holds - this.number(this.roomOwnValue)} more than ${this.roomNameValue}.`)
    }
    rows.forEach((row) => {
      const gone = row.current - row.count
      if (gone <= 0) return
      // Seats that were added for this comp go away with the tickets.
      const back = row.quantity === null ? 0 : Math.min(gone, row.added)
      if (back > 0) lines.push(`${row.name} goes back to ${this.seats(row.quantity - back)}.`)
      const freed = gone - back
      if (freed > 0) lines.push(`${freed} ${row.name} ${freed === 1 ? "seat goes" : "seats go"} back on sale.`)
    })

    this.linesTarget.replaceChildren(...lines.map((text) => {
      const item = document.createElement("li")
      item.textContent = text
      return item
    }))
  }

  limitWords(left, net) {
    if (this.ownLimitValue) return left === 0 ? "You have no comps left to issue for this date." : `You can issue ${left} more ${left === 1 ? "comp" : "comps"} for this date, and this adds ${net}.`
    return left === 0 ? `This date has no comps left to issue, and this adds ${net}.` : `This date has ${left} ${left === 1 ? "comp" : "comps"} left to issue, and this adds ${net}.`
  }

  newOnes(n, what) {
    const whose = `${this.guestValue}'s`
    if (n === 1) return `The new ${what} is ${whose}`
    return n === 2 ? `Both new ${what}s are ${whose}` : `The ${n} new ${what}s are ${whose}`
  }

  lower(text) { return text.charAt(0).toLowerCase() + text.slice(1) }
  seats(n) { return `${n} ${n === 1 ? "seat" : "seats"}` }
  people(n) { return `${n} ${n === 1 ? "person" : "people"}` }

  sentence(parts) {
    if (parts.length <= 1) return parts.join("")
    if (parts.length === 2) return parts.join(" and ")
    return `${parts.slice(0, -1).join(", ")}, and ${parts[parts.length - 1]}`
  }

  number(value) { return value === "" || value === undefined ? null : parseInt(value, 10) }
}
