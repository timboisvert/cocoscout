import { Controller } from "@hotwired/stimulus"

// Which room of a venue, behind a small link. A venue's known rooms are there
// to choose: a few as buttons, more in a list. Either way the last choice is
// another room, which is entered; a venue with no known rooms only has that.
export default class extends Controller {
    names = []
    static targets = ["link", "field", "value", "few", "many", "another", "typed", "button"]
    static FEW = 6
    static ANOTHER = "Another room"

    // The venue was chosen, or changed: its rooms, and nothing chosen yet.
    known({ detail }) {
        this.names = detail.names
        const few = this.names.length > 0 && this.names.length <= this.constructor.FEW
        const many = this.names.length > this.constructor.FEW
        this.fewTarget.replaceChildren(...(few ? [...this.names, this.constructor.ANOTHER].map((name, index) => this.drawButton(name, index === this.names.length)) : []))
        this.manyTarget.replaceChildren(...(many ? [new Option("Choose a room", ""), ...this.names.map((name) => new Option(name, name)), new Option(this.constructor.ANOTHER, "another")] : []))
        this.fewTarget.classList.toggle("hidden", !few)
        this.manyTarget.classList.toggle("hidden", !many)
        this.typedTarget.value = ""
        this.set("")
        this.entering(this.names.length === 0)
        this.show(false)
    }

    // Filled in to edit: the room it has.
    fill() {
        const room = this.valueTarget.value
        if (!room) return
        const listed = this.names.includes(room)
        this.show(true)
        this.entering(!listed)
        if (!listed) this.typedTarget.value = room
        this.press(listed ? room : "another")
    }

    open() {
        this.show(true)
        this.field.focus()
    }

    // Pressing the one chosen leaves it out again.
    choose(event) {
        const was = event.currentTarget.ariaPressed === "true"
        this.pick(was ? "" : event.currentTarget.dataset.room)
    }

    chooseFromMany() { this.pick(this.manyTarget.value) }

    type() { this.set(this.typedTarget.value) }

    pick(room) {
        const another = room === "another"
        this.press(room)
        this.entering(another)
        this.set(another ? this.typedTarget.value : room)
        if (another) this.typedTarget.focus()
    }

    press(room) {
        this.fewTarget.querySelectorAll("button").forEach((button) => { button.ariaPressed = String(button.dataset.room === room) })
        if (this.names.length > this.constructor.FEW) this.manyTarget.value = room
    }

    set(room) { this.valueTarget.value = room }

    entering(shown) { this.anotherTarget.classList.toggle("hidden", !shown) }

    show(shown) {
        this.linkTarget.classList.toggle("hidden", shown)
        this.fieldTarget.classList.toggle("hidden", !shown)
    }

    drawButton(name, another) {
        const button = this.buttonTarget.content.firstElementChild.cloneNode(true)
        button.textContent = name
        button.dataset.room = another ? "another" : name
        return button
    }

    get field() {
        if (this.names.length === 0) return this.typedTarget
        return this.names.length > this.constructor.FEW ? this.manyTarget : this.fewTarget.firstElementChild
    }
}
