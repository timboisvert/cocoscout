import { Controller } from "@hotwired/stimulus"

// What a venue finder just added, or changed, has a page of its own: open it.
export default class extends Controller {
    open(event) { if (event.detail.path) window.Turbo.visit(event.detail.path, { action: event.detail.path === location.pathname ? "replace" : "advance" }) }
}
