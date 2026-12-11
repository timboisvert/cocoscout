import { Controller } from "@hotwired/stimulus"

// The seat chart designer's page (manage/seat_charts/design.html.erb).
// The designer itself is in app/javascript/seat_designer and is loaded
// here, when its page is opened, so no other page downloads it.
export default class extends Controller {
  static values = { document: Object, url: String }

  async connect() {
    const { start } = await import("seat_designer/app")
    if (this.element.isConnected) this.designer = start(this.element, { document: this.documentValue, url: this.urlValue })
  }

  disconnect() {
    this.designer?.stop()
    this.designer = null
  }
}
