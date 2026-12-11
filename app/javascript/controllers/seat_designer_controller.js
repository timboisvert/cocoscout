import { Controller } from "@hotwired/stimulus"

// The seat chart designer's page (manage/seat_charts/design.html.erb).
// The designer itself is in app/javascript/seat_designer and is loaded
// here, when its page is opened, so no other page downloads it. A phone
// has no room for it and shows the chart as a picture.
export default class extends Controller {
  static values = { document: Object, url: String }
  static targets = ["designer", "picture"]

  async connect() {
    const [{ start }, { picture }] = await Promise.all([import("seat_designer/app"), import("seat_designer/picture")])
    if (!this.element.isConnected) return
    if (this.hasPictureTarget) picture(this.pictureTarget, this.documentValue)
    this.designer = start(this.designerTarget, { document: this.documentValue, url: this.urlValue })
  }

  disconnect() {
    this.designer?.stop()
    this.designer = null
  }
}
