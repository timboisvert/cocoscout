import { Controller } from "@hotwired/stimulus"

// The New audition window (1.5.3): the production list goes with "A
// production", and "A video with the request" shows only for the two ways
// where the video is not already the audition.
export default class extends Controller {
  static targets = ["production", "organization", "video"]

  connect() { this.for(); this.how() }

  for() {
    const org = this.element.querySelector("input[name='audition[for_kind]']:checked")?.value === "organization"
    if (this.hasProductionTarget) this.productionTarget.disabled = org
    this.organizationTarget.disabled = !org
  }

  how() {
    const how = this.element.querySelector("input[name='audition[auditions_by]']:checked")?.value
    this.videoTarget.classList.toggle("hidden", !["in_person", "request"].includes(how))
  }
}
