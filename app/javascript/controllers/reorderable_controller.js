import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="reorderable"
// Provides drag-and-drop reordering for list items using native HTML5 drag API,
// plus moveUp / moveDown actions for buttons (phones don't drag, and neither
// do keyboards).
//
// Lists can nest (a payout run's Pay order window: groups, and people in each
// group). An item only ever moves within its own list: a drag that started in
// an inner item is ignored by the outer item it bubbles through, and nothing
// drops into a list it didn't come from.
const MOVED = "reorderable-moved"

export default class extends Controller {
    static targets = ["list"]
    static values = {
        handle: { type: String, default: ".drag-handle" },
        autoSave: { type: Boolean, default: true }
    }

    connect() {
        this.injectStyles()
        this.listTargets.forEach(list => this.setupList(list))
        this.refocusMovedRow()
    }

    // A row moved with the arrow keys is saved, and the save redraws the
    // list: the keyboard goes back to that row's grip, so it can be moved
    // again. Rows say who they are with data-row-key.
    refocusMovedRow() {
        // A browser that refuses sessionStorage only loses this nicety.
        let moved
        try { moved = JSON.parse(sessionStorage.getItem(MOVED) || "null") } catch { return }
        if (!moved) return
        if (Date.now() - moved.at > 10000) return sessionStorage.removeItem(MOVED)
        // Only this controller's own rows: a list inside this one has its own controller and its own grips.
        const rows = this.listTargets.flatMap(list => Array.from(list.querySelectorAll(":scope > [data-row-key]")))
        const row = rows.find(item => item.dataset.rowKey === moved.key)
        if (!row) return
        sessionStorage.removeItem(MOVED)
        const grip = row.querySelector(this.handleValue)
        if (grip && grip.offsetParent) grip.focus({ preventScroll: true })
    }

    setupList(list) {
        const items = list.querySelectorAll(":scope > [data-position]")
        items.forEach(item => this.setupItem(item))
        // A heading in the list that rows can be dropped on, never dragged:
        // what is dropped on it goes right after it (data-drop-only).
        list.querySelectorAll(":scope > [data-drop-only]").forEach(item => {
            item.addEventListener("dragover", (e) => this.dragOver(e, item))
            item.addEventListener("dragenter", (e) => this.dragEnter(e, item))
            item.addEventListener("dragleave", (e) => this.dragLeave(e, item))
            item.addEventListener("drop", (e) => this.drop(e, item))
        })
    }

    setupItem(item) {
        const handle = item.querySelector(this.handleValue)
        if (!handle) return

        // Make the handle trigger drag on the item
        handle.addEventListener("mousedown", () => {
            item.setAttribute("draggable", "true")
        })

        handle.addEventListener("mouseup", () => {
            item.removeAttribute("draggable")
        })

        item.addEventListener("dragstart", (e) => this.dragStart(e, item))
        item.addEventListener("dragend", (e) => this.dragEnd(e, item))
        item.addEventListener("dragover", (e) => this.dragOver(e, item))
        item.addEventListener("dragenter", (e) => this.dragEnter(e, item))
        item.addEventListener("dragleave", (e) => this.dragLeave(e, item))
        item.addEventListener("drop", (e) => this.drop(e, item))
    }

    dragStart(e, item) {
        if (e.target !== item) return
        this.draggedItem = item
        item.classList.add("reorderable-dragging")
        e.dataTransfer.effectAllowed = "move"
        e.dataTransfer.setData("text/plain", item.dataset.position)

        // Delayed to allow the drag image to be captured first
        setTimeout(() => {
            item.classList.add("reorderable-ghost")
        }, 0)
    }

    dragEnd(e, item) {
        if (e.target !== item) return
        item.removeAttribute("draggable")
        item.classList.remove("reorderable-dragging", "reorderable-ghost")
        this.draggedItem = null

        // Remove all drop indicators
        document.querySelectorAll(".reorderable-drop-indicator").forEach(el => el.remove())
        document.querySelectorAll(".reorderable-drop-above, .reorderable-drop-below").forEach(el => {
            el.classList.remove("reorderable-drop-above", "reorderable-drop-below")
        })
    }

    dragOver(e, item) {
        if (!this.draggedItem || this.draggedItem === item) return
        if (this.draggedItem.parentNode !== item.parentNode) return
        e.preventDefault()
        e.dataTransfer.dropEffect = "move"

        // Determine if we're above or below the center of the item
        const rect = item.getBoundingClientRect()
        const midY = rect.top + rect.height / 2
        const isAbove = !item.hasAttribute("data-drop-only") && e.clientY < midY

        // Remove previous indicators
        item.classList.remove("reorderable-drop-above", "reorderable-drop-below")

        // Add appropriate indicator
        if (isAbove) {
            item.classList.add("reorderable-drop-above")
        } else {
            item.classList.add("reorderable-drop-below")
        }
    }

    dragEnter(e, item) {
        if (!this.draggedItem || this.draggedItem === item) return
        if (this.draggedItem.parentNode !== item.parentNode) return
        e.preventDefault()
    }

    dragLeave(e, item) {
        // Only remove if we're actually leaving the item (not entering a child)
        if (!item.contains(e.relatedTarget)) {
            item.classList.remove("reorderable-drop-above", "reorderable-drop-below")
        }
    }

    drop(e, item) {
        if (!this.draggedItem || this.draggedItem === item) return
        if (this.draggedItem.parentNode !== item.parentNode) return
        e.preventDefault()

        const rect = item.getBoundingClientRect()
        const midY = rect.top + rect.height / 2
        const insertBefore = !item.hasAttribute("data-drop-only") && e.clientY < midY

        const list = item.parentNode
        if (insertBefore) {
            list.insertBefore(this.draggedItem, item)
        } else {
            list.insertBefore(this.draggedItem, item.nextSibling)
        }

        // Remove drop indicators
        item.classList.remove("reorderable-drop-above", "reorderable-drop-below")

        this.updatePositions(list)

        if (this.autoSaveValue) {
            this.autoSave()
        }
    }

    injectStyles() {
        if (document.getElementById('reorderable-styles')) return

        const style = document.createElement('style')
        style.id = 'reorderable-styles'
        style.textContent = `
            .reorderable-ghost {
                opacity: 0.4;
            }
            .reorderable-dragging {
                cursor: grabbing !important;
            }
            .reorderable-drop-above {
                position: relative;
            }
            .reorderable-drop-above::before {
                content: '';
                position: absolute;
                top: -2px;
                left: 0;
                right: 0;
                height: 3px;
                background: rgb(236, 72, 153);
                border-radius: 2px;
                z-index: 10;
            }
            .reorderable-drop-below {
                position: relative;
            }
            .reorderable-drop-below::after {
                content: '';
                position: absolute;
                bottom: -2px;
                left: 0;
                right: 0;
                height: 3px;
                background: rgb(236, 72, 153);
                border-radius: 2px;
                z-index: 10;
            }
        `
        document.head.appendChild(style)
    }

    moveUp(event) {
        this.move(event, -1)
    }

    moveDown(event) {
        this.move(event, 1)
    }

    move(event, by) {
        const item = event.currentTarget.closest("[data-position]")
        if (!item) return
        const list = item.parentNode
        if (by < 0 && item.previousElementSibling) {
            list.insertBefore(item, item.previousElementSibling)
        } else if (by > 0 && item.nextElementSibling) {
            list.insertBefore(item.nextElementSibling, item)
        } else {
            return
        }
        this.updatePositions(list)
        event.currentTarget.focus()
        if (event.type === "keydown" && item.dataset.rowKey) {
            try { sessionStorage.setItem(MOVED, JSON.stringify({ key: item.dataset.rowKey, at: Date.now() })) } catch { /* no storage: the row still moves */ }
        }
        if (this.autoSaveValue) this.autoSave()
    }

    updatePositions(list) {
        const items = list.querySelectorAll(":scope > [data-position]")
        items.forEach((item, index) => {
            const input = item.querySelector("input[name*='[position]']")
            if (input) {
                input.value = index
            }
            item.dataset.position = index
        })
    }

    autoSave() {
        // Find the parent form and submit it
        const form = this.element.closest('form') || document.getElementById('performance-history-form') || document.getElementById('training-form')
        if (form) {
            form.requestSubmit()
        }
    }
}
