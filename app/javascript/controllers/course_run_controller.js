import { Controller } from "@hotwired/stimulus"

// A course run's page (the courses refresh). A student's dot menu opens one
// of the page's own windows, pointed at that student: the window's form
// gets the student's address, and their name and amounts are put in its
// words.
export default class extends Controller {
    point({ params: { sheet, url, fill, choose, value } }) {
        const window = document.getElementById(sheet)
        if (!window) return
        const form = window.querySelector("form")
        if (form) form.action = url
        Object.entries(fill || {}).forEach(([key, words]) => {
            window.querySelectorAll(`[data-fill="${key}"]`).forEach(el => { el.textContent = words })
            window.querySelectorAll(`[data-show-if="${key}"]`).forEach(el => { el.classList.toggle("hidden", !words) })
        })
        window.querySelectorAll("input[type=checkbox]").forEach(box => { box.checked = false })
        // A window that starts from what is set now (what an instructor is paid).
        const chooser = window.querySelector("[data-choose]")
        if (chooser && choose) chooser.value = choose
        const amount = window.querySelector("[data-value]")
        if (amount) amount.value = value === undefined ? "" : value
        window.classList.remove("hidden")
    }
}
