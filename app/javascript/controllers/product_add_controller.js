import { Controller } from "@hotwired/stimulus"

// The Add a product modal on a show's page (manage/ticket_listings/_add_product_modal):
// one of two halves at a time (someone from another site, or an order here),
// the other disabled so its fields aren't sent; the order list filtered as
// you type; the site list's "Another site…" opening a name field; and what
// they paid following the product and how many until it's typed over.
export default class extends Controller {
  static targets = ["elsewhere", "order", "orderRow", "noMatch", "paidSite", "site", "newSite", "product", "quantity", "amount"]

  connect() {
    this.typed = false
    this.modeChanged()
    this.paidChanged()
    this.siteTargets.forEach((site) => this.showNewSite(site))
  }

  modeChanged() {
    const mode = this.element.querySelector("input[name='for']:checked")?.value
    this.elsewhereTarget.disabled = mode !== "elsewhere"
    this.orderTarget.disabled = mode !== "order"
    if (mode === "order") this.paidChanged()
  }

  paidChanged() {
    const paid = this.element.querySelector("input[name='paid_on']:checked")?.value
    this.paidSiteTarget.disabled = paid !== "elsewhere"
  }

  siteChanged(event) {
    this.showNewSite(event.target.closest("[data-product-add-target='site']"))
  }

  showNewSite(site) {
    const select = site.querySelector("select")
    const name = site.querySelector("[data-product-add-target='newSite']")
    const isNew = select.value === "new"
    name.classList.toggle("hidden", !isNew)
    name.required = isNew
    if (isNew) name.focus()
  }

  filter(event) {
    const q = event.target.value.trim().toLowerCase()
    let shown = 0
    this.orderRowTargets.forEach((row) => {
      const match = q === "" || row.dataset.search.includes(q)
      row.classList.toggle("hidden", !match)
      if (match) shown += 1
    })
    this.noMatchTarget.classList.toggle("hidden", shown > 0 || this.orderRowTargets.length === 0)
  }

  // Enter in the search box picks the only match instead of sending the form.
  keepOpen(event) {
    const visible = this.orderRowTargets.filter((row) => !row.classList.contains("hidden"))
    if (visible.length === 1) {
      event.preventDefault()
      visible[0].querySelector("input[type='radio']").checked = true
    }
  }

  amountTyped() {
    this.typed = true
  }

  reprice() {
    if (this.typed) return
    const option = this.productTarget.selectedOptions[0]
    if (!option) return
    const cents = parseInt(option.dataset.priceCents || "0", 10) * Math.max(parseInt(this.quantityTarget.value || "1", 10), 1)
    this.amountTarget.value = (cents / 100).toFixed(2)
  }
}
