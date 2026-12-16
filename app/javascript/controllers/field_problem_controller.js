import { Controller } from "@hotwired/stimulus"

// What is wrong with a field, until the field changes: once someone types in
// it, "Enter your name." isn't true anymore. On the element around a field
// and its problem.
//
//   <div data-controller="field-problem" data-action="input->field-problem#clear">
//     <input aria-invalid="true" class="border-pink-500">
//     <p data-field-problem-target="problem">Enter your name.</p>
//   </div>
export default class extends Controller {
    static targets = ["problem"]

    clear(event) {
        if (!this.hasProblemTarget) return

        this.problemTarget.remove()
        event.target.removeAttribute("aria-invalid")
        event.target.removeAttribute("aria-describedby")
        event.target.classList.replace("border-pink-500", "border-gray-300")
    }
}
