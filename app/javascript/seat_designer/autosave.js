// Every change saves by itself: the whole chart goes to the server a moment
// after the last change, one save at a time. The server answers with the
// chart as it stored it; only its facts are taken from that (the version
// to save against, what the chart holds, the room's checks, and what is
// sold or priced), never places, so a change made while the save was on
// its way is not undone.
//
//   onState("saving" | "saved" | "waiting" | "refused" | "stale", words)

const PAUSE = 700
const RETRY = 4000

export class Autosave {
  constructor({ store, url, onState }) {
    this.store = store
    this.url = url
    this.onState = onState
    this.saved = store.version
    this.busy = false
    this.stopped = false
    this.timer = null
    store.on((what) => { if (what === "change") this.schedule() })
  }

  get dirty() { return this.saved !== this.store.version || this.busy }

  schedule(pause = PAUSE) {
    if (this.stopped) return
    clearTimeout(this.timer)
    this.onState("saving")
    this.timer = setTimeout(() => this.save(), pause)
  }

  async save() {
    if (this.busy || this.stopped) return
    if (this.saved === this.store.version) return this.onState("saved")
    this.busy = true
    const sending = this.store.version
    const doc = this.store.doc
    let response, body
    try {
      response = await fetch(this.url, {
        method: "PUT",
        headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content || "" },
        credentials: "same-origin",
        body: JSON.stringify({ document: { lock_version: doc.lock_version, name: doc.name, ...this.store.content() } })
      })
      body = await response.json()
    } catch (error) {
      this.busy = false
      this.onState("waiting", "Not saved yet. Trying again.")
      this.timer = setTimeout(() => this.save(), RETRY)
      return
    }
    this.busy = false

    if (response.status === 409) {
      this.stopped = true
      return this.onState("stale", body.error)
    }
    if (!response.ok) {
      // The server would not take it: show what it said, and go back to
      // the chart as the server has it.
      if (body.document) {
        this.store.replace(body.document)
        this.saved = this.store.version
      }
      return this.onState("refused", body.error || "That could not be saved.")
    }

    this.saved = sending
    this.takeFacts(body.document)
    if (this.saved === this.store.version) this.onState("saved")
    else this.schedule(0)
  }

  takeFacts(server) {
    const doc = this.store.doc
    Object.assign(doc, { lock_version: server.lock_version, summary: server.summary, checks: server.checks, name: server.name })
    const sections = new Map(server.sections.map((section) => [section.key, section]))
    for (const section of doc.sections) {
      const theirs = sections.get(section.key)
      if (!theirs) continue
      section.locked = theirs.locked
      section.priced = theirs.priced
      const sold = new Set(theirs.seats.filter((seat) => seat.sold).map((seat) => seat.key))
      for (const seat of section.seats || []) seat.sold = sold.has(seat.key)
    }
    this.store.emit("facts")
  }
}
