import { Controller } from "@hotwired/stimulus"

// A short list of names to change in place: Add puts an empty one at the end,
// and a row's Remove takes it off the list when the form is saved.
export default class extends Controller {
  static targets = ["rows", "row", "blank"]

  add() {
    this.rowsTarget.append(this.blankTarget.content.cloneNode(true))
    this.rowsTarget.lastElementChild.focus()
  }

  remove(event) {
    const { labelId } = event.currentTarget.dataset
    const row = event.currentTarget.closest("[data-list-editor-target='row']")
    row.replaceWith(Object.assign(document.createElement("input"), { type: "hidden", name: "remove[]", value: labelId }))
  }
}
