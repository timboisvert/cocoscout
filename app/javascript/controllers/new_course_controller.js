import { Controller } from "@hotwired/stimulus"

// The window that starts a course (manage/course_starts/_window): what it
// asks depends on which course, whether it is on a contract, and how that
// contract prices it. Every part carries data-when, the words that must all
// be true for it to show: "new" or "existing" (the course), "own" or
// "contract" (the run), "contract-<id>" (the contract chosen), "priced" (the
// price is asked), "share" or "amount" (the instructor's pay), and "fixed".
export default class extends Controller {
  static targets = ["course", "contract", "pay"]

  connect() {
    this.refresh()
  }

  refresh() {
    const words = new Set()
    words.add(!this.hasCourseTarget || this.courseTarget.value === "new" ? "new" : "existing")
    const source = this.element.querySelector("input[name='course_run[source]']:checked")
    const onContract = source && source.value === "contract"
    words.add(onContract ? "contract" : "own")
    let priced = true
    if (onContract && this.hasContractTarget && this.contractTarget.value) {
      words.add(`contract-${this.contractTarget.value}`)
      priced = this.contractTarget.selectedOptions[0].dataset.payWhatYouCan !== "true"
    }
    if (priced) words.add("priced")
    const pricing = this.element.querySelector("input[name='course_run[pricing]']:checked")
    if (!pricing || pricing.value === "fixed") words.add("fixed")
    if (this.hasPayTarget) words.add({ percentage: "share", flat: "amount" }[this.payTarget.value] || "nothing")

    this.element.querySelectorAll("[data-when]").forEach((part) => {
      part.classList.toggle("hidden", !part.dataset.when.split(" ").every((word) => words.has(word)))
    })
  }
}
