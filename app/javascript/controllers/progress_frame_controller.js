import { Controller } from "@hotwired/stimulus"

// A page that shows work finishing while a job does it: the record page of a
// date change (Manage::DateChangesController#show) and a payout run while
// it's being paid (Manage::PayoutBatchesController#show). While the job is
// still going, the progress frame reloads every two seconds, so each step,
// or each payee, is seen finishing.
//
// This sits on an element INSIDE the frame, not on the frame: a frame keeps
// its own element and attributes when it reloads and only its contents are
// replaced, so a controller on the frame would connect once, with the first
// answer's "finished", and never again. Inside, every reload connects a new
// one that reads the fresh value, and the reloading stops by itself once the
// contents say everything is done.
//
// doneUrl (optional): where to go once it's done, for a page whose other
// parts change with the result. The frame is only drawn while the job is
// going, so "finished" with a doneUrl is always the answer to a reload.
export default class extends Controller {
  static values = { finished: Boolean, every: { type: Number, default: 2000 }, doneUrl: String }

  connect() {
    if (!this.finishedValue) {
      this.timer = setTimeout(() => this.reload(), this.everyValue)
    } else if (this.doneUrlValue) {
      if (window.Turbo) window.Turbo.visit(this.doneUrlValue, { action: "replace" })
      else window.location.replace(this.doneUrlValue)
    }
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  reload() {
    const frame = this.element.closest("turbo-frame")
    if (frame && typeof frame.reload === "function") frame.reload()
  }
}
