// The designer's modals: opened and closed from its own code, closed by
// their X, Cancel, the dark around them, or Escape, and accepted by Enter.
// The markup is in the page (pink header, pink accept button), so the
// words stay in one place.

const open = []
let listening = false

export function openModal(element, { onAccept = null, onClose = null } = {}) {
  listen()
  element.classList.remove("hidden")
  open.push({ element, onAccept, onClose })
  const first = element.querySelector("[autofocus]") || element.querySelector("input:not([type=radio]):not([type=checkbox]):not([disabled]), select:not([disabled])")
  first?.focus()
  first?.select?.()
}

export function closeModal(element) {
  const at = open.findIndex((one) => one.element === element)
  if (at < 0) return
  const [closed] = open.splice(at, 1)
  element.classList.add("hidden")
  closed.onClose?.()
}

export function modalOpen() {
  return open.length > 0
}

function listen() {
  if (listening) return
  listening = true
  document.addEventListener("keydown", (event) => {
    const top = open[open.length - 1]
    if (!top) return
    if (event.key === "Escape") {
      event.preventDefault()
      closeModal(top.element)
    } else if (event.key === "Enter" && top.onAccept && !event.target.closest?.("textarea, button, a")) {
      event.preventDefault()
      top.onAccept()
    }
  })
  document.addEventListener("click", (event) => {
    const top = open[open.length - 1]
    if (!top || !top.element.contains(event.target)) return
    if (event.target === top.element || event.target.closest("[data-designer-close]")) closeModal(top.element)
  })
}
