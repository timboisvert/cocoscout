// Choosing a date on a ticket page loads that date's page (so each date keeps
// its own address). This keeps the buyer where they were: the picker stays at
// the same height on the screen, and the rail keeps its month, weekday chip
// and sideways scroll, instead of the page jumping to the top.

const KEY = "cocoscout:ticket-date-place"
const FRESH_MS = 15000

export function rememberPlace(element, extra = {}) {
  const anchor = element.closest("[data-ticket-date-place]") || element
  try {
    sessionStorage.setItem(KEY, JSON.stringify({ top: anchor.getBoundingClientRect().top, at: Date.now(), ...extra }))
  } catch (_) { /* private mode: the page just starts at the top */ }
}

export function readPlace() {
  try {
    const place = JSON.parse(sessionStorage.getItem(KEY) || "null")
    return place && Date.now() - place.at < FRESH_MS ? place : null
  } catch (_) {
    return null
  }
}

function forgetPlace() {
  try { sessionStorage.removeItem(KEY) } catch (_) { /* nothing kept */ }
}

// Turbo scrolls to the top before turbo:load, so put the picker back after it.
document.addEventListener("turbo:load", () => {
  const place = readPlace()
  if (!place) return
  const anchor = document.querySelector("[data-ticket-date-place]")
  if (anchor) window.scrollTo(0, anchor.getBoundingClientRect().top + window.scrollY - place.top)
  // The rail reads it as it connects; let it, then drop it so a reload starts fresh.
  setTimeout(forgetPlace, 1000)
})
