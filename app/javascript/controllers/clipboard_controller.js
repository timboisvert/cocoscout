import { Controller } from "@hotwired/stimulus"

const CHECK_PATH = `<path stroke-linecap="round" stroke-linejoin="round" d="M4.5 12.75l6 6 9-13.5" />`

// Connects to data-controller="clipboard"
export default class extends Controller {
  static targets = ["textField", "button"]

  copy(event) {
    const text = this.textFieldTarget.value
    const button = event?.currentTarget || this.buttonTarget
    navigator.clipboard.writeText(text)
      .then(() => {
        this.showCopied(button)
      })
      .catch((error) => {
        console.error("=== CLIPBOARD COPY FAILED ===", error)
      });
  }

  // Briefly turns the button green with a check (and "Copied" when the button
  // has words), then puts back exactly what it had: its HTML, its classes, and
  // its inline style. Nothing is added that the button didn't start with, so a
  // white "Copy" button comes back white with its gray text.
  showCopied(button) {
    if (!button) return

    // Save the originals once, not while the copied state is showing.
    if (!button._clipboardOriginal) {
      button._clipboardOriginal = {
        html: button.innerHTML,
        className: button.className,
        style: button.getAttribute("style")
      }
    }
    clearTimeout(button._clipboardTimer)

    const hasWords = button.textContent.trim().length > 0
    button.innerHTML = hasWords
      ? `<svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" stroke-width="2" stroke="currentColor" class="w-4 h-4 shrink-0" aria-hidden="true">${CHECK_PATH}</svg><span>Copied</span>`
      : `<svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" stroke-width="1.5" stroke="currentColor" class="size-6" aria-hidden="true">${CHECK_PATH}</svg>`
    // Inline style wins over whatever variant classes the button carries.
    button.style.backgroundColor = "#22c55e"
    button.style.borderColor = "#22c55e"
    button.style.color = "#ffffff"

    button._clipboardTimer = setTimeout(() => {
      const original = button._clipboardOriginal
      button.innerHTML = original.html
      button.className = original.className
      if (original.style === null) {
        button.removeAttribute("style")
      } else {
        button.setAttribute("style", original.style)
      }
      button._clipboardOriginal = null
      button._clipboardTimer = null
    }, 2000)
  }
}
