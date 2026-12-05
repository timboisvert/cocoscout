import { Controller } from "@hotwired/stimulus"

// The pricing page's "Pay monthly / Pay yearly" switch (Tim, 2026-12-03).
// Each "swap" target carries its words for both periods (data-monthly,
// data-yearly); each "link" target wraps the Go Pro link and carries the
// address for both. Nothing changes until someone presses a choice, so the
// page as served reads the way the tier cards do everywhere else.
export default class extends Controller {
    static targets = ["choice", "swap", "link"]

    choose(event) {
        const period = event.currentTarget.dataset.period
        this.choiceTargets.forEach((choice) => {
            const chosen = choice.dataset.period === period
            choice.setAttribute("aria-pressed", chosen)
            choice.classList.toggle("bg-white", chosen)
            choice.classList.toggle("shadow-sm", chosen)
        })
        this.swapTargets.forEach((swap) => { swap.textContent = swap.dataset[period] })
        this.linkTargets.forEach((wrap) => {
            const link = wrap.querySelector("a")
            if (link) link.href = wrap.dataset[period]
        })
    }
}
