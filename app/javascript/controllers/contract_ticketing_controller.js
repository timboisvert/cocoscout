import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

// The Tickets step's lists (under "On CocoScout"): ticket tiers and discount
// codes, each managed through a modal. A tier can be edited after it's added,
// and tiers can be reordered by dragging the handle or with the arrows (the
// order is the order buyers see). Everything serializes into a hidden JSON
// field for the submit:
//   { tiers: [{name, price, quantity}], discounts: [{code, amount, amount_type, applies_to, tier_names}],
//     cocoscout, list_on_cocoscout, tickets_url }
// quantity is the tier's seats (null = no limit). cocoscout is the answer to
// where these nights' tickets are: "on_sale" / "setup_only" on CocoScout, or
// "none" (then tickets_url says where). list_on_cocoscout mirrors it for
// older readers (see TicketListingSync).
export default class extends Controller {
    static targets = [
        "tierList", "tierModal", "tierModalTitle", "tierModalSave", "tierName", "tierPrice", "tierSeats", "tierError",
        "listOnCocoscout", "cocoscoutMode", "ticketsUrl", "openSales", "openSalesHint",
        "discountList", "discountModal", "discountError",
        "discountCode", "discountAmount", "discountType",
        "discountTierWrapper", "discountTiers",
        "ticketingJson"
    ]
    static values = { existing: Object }

    connect() {
        const existing = this.existingValue || {}
        this.tiers = Array.isArray(existing.tiers) ? existing.tiers : []
        // Accept both the new list and a single legacy discount.
        this.discounts = Array.isArray(existing.discounts)
            ? existing.discounts
            : (existing.discount && existing.discount.code ? [existing.discount] : [])
        // What the switch was set to, kept while it's forced off for want of tiers.
        this.openSalesWanted = this.hasOpenSalesTarget ? this.openSalesTarget.checked : true
        if (this.hasOpenSalesTarget) {
            this.openSalesTarget.addEventListener("change", () => { this.openSalesWanted = this.openSalesTarget.checked })
        }
        this.renderTiers()
        this.renderDiscounts()
        this.serialize()
    }

    // --- Ticket tiers -----------------------------------------------------

    // Add a tier, or (from a row's pencil) edit the one at data-index.
    openTierModal(event) {
        const index = event?.currentTarget?.dataset?.index
        this.editingTier = index === undefined ? null : parseInt(index, 10)
        const tier = this.editingTier === null ? null : this.tiers[this.editingTier]
        this.tierNameTarget.value = tier ? tier.name : ""
        this.tierPriceTarget.value = tier ? Number(tier.price).toFixed(2) : ""
        if (this.hasTierSeatsTarget) this.tierSeatsTarget.value = tier && tier.quantity ? tier.quantity : ""
        if (this.hasTierModalTitleTarget) this.tierModalTitleTarget.textContent = tier ? "Edit this ticket tier" : "Add a ticket tier"
        if (this.hasTierModalSaveTarget) {
            const label = this.tierModalSaveTarget.querySelector("span") || this.tierModalSaveTarget
            label.textContent = tier ? "Save tier" : "Add tier"
        }
        this.hideError(this.tierErrorTarget)
        this.showModal(this.tierModalTarget)
        this.tierNameTarget.focus()
    }

    closeTierModal() { this.hideModal(this.tierModalTarget) }

    // Enter inside a modal accepts the modal (Tim, 2026-11-18). The modals
    // sit inside the page's own form, so without this Enter submitted that
    // form: the wizard moved on and what was typed in the modal was lost.
    enterTier(event) { this.acceptOnEnter(event, () => this.addTier()) }
    enterDiscount(event) { this.acceptOnEnter(event, () => this.addDiscount()) }

    acceptOnEnter(event, accept) {
        // A focused button does its own thing on Enter (Cancel, the X, Add).
        if (event.target.closest("button")) return
        event.preventDefault()
        accept()
    }

    addTier() {
        const name = this.tierNameTarget.value.trim()
        const price = parseFloat(this.tierPriceTarget.value)

        if (!name) return this.showError(this.tierErrorTarget, "Give the tier a name.")
        if (isNaN(price) || price < 0) return this.showError(this.tierErrorTarget, "Enter a price of zero or more.")
        const seatsText = this.hasTierSeatsTarget ? this.tierSeatsTarget.value.trim() : ""
        const quantity = seatsText === "" ? null : parseInt(seatsText, 10)
        if (quantity !== null && (isNaN(quantity) || quantity < 1)) return this.showError(this.tierErrorTarget, "Seats must be at least 1, or blank for no limit.")
        const editing = this.editingTier ?? null
        if (this.tiers.some((t, i) => i !== editing && t.name.toLowerCase() === name.toLowerCase())) {
            return this.showError(this.tierErrorTarget, "You already have a tier with that name.")
        }

        if (editing === null) {
            this.tiers.push({ name, price, quantity })
        } else {
            // A renamed tier keeps the codes that were limited to it.
            const before = this.tiers[editing].name
            this.discounts.forEach(d => {
                if (Array.isArray(d.tier_names)) d.tier_names = d.tier_names.map(n => (n === before ? name : n))
            })
            this.tiers[editing] = { ...this.tiers[editing], name, price, quantity }
        }
        this.editingTier = null
        this.closeTierModal()
        this.renderTiers()
        this.renderDiscounts()
        this.serialize()
    }

    // --- Reordering: the arrows, and dragging by the handle ----------------

    moveTierUp(event) { this.moveTier(parseInt(event.currentTarget.dataset.index, 10), -1) }
    moveTierDown(event) { this.moveTier(parseInt(event.currentTarget.dataset.index, 10), 1) }

    moveTier(from, by) {
        this.placeTier(from, from + by)
    }

    placeTier(from, to) {
        if (isNaN(from) || isNaN(to) || from === to || to < 0 || to >= this.tiers.length) return
        const [tier] = this.tiers.splice(from, 1)
        this.tiers.splice(to, 0, tier)
        this.renderTiers()
        this.serialize()
    }

    // A row only drags once its handle is pressed, so text in it still selects.
    armTierDrag(event) {
        const row = event.currentTarget.closest("[data-tier-row]")
        if (row) row.setAttribute("draggable", "true")
    }

    tierDragStart(event) {
        const row = event.currentTarget
        this.draggedTier = parseInt(row.dataset.index, 10)
        event.dataTransfer.effectAllowed = "move"
        event.dataTransfer.setData("text/plain", String(this.draggedTier))
        row.classList.add("opacity-50")
    }

    tierDragOver(event) {
        if (this.draggedTier === undefined || this.draggedTier === null) return
        event.preventDefault()
        event.dataTransfer.dropEffect = "move"
        this.tierListTarget.querySelectorAll("[data-tier-row]").forEach(row => row.classList.remove("ring-2", "ring-pink-300"))
        event.currentTarget.classList.add("ring-2", "ring-pink-300")
    }

    tierDrop(event) {
        if (this.draggedTier === undefined || this.draggedTier === null) return
        event.preventDefault()
        const to = parseInt(event.currentTarget.dataset.index, 10)
        const from = this.draggedTier
        this.draggedTier = null
        this.placeTier(from, to)
    }

    tierDragEnd() {
        this.draggedTier = null
        this.renderTiers()
    }

    // "Start from a ticket set" (TicketSet): the set's tiers take the place
    // of the list, after a yes when there is a list to lose. A discount code
    // limited to a tier that goes loses that limit, as removing a tier does.
    async useSet(event) {
        const button = event.currentTarget
        const tiers = JSON.parse(button.dataset.tiers || "[]")
        if (this.tiers.length > 0) {
            const count = this.tiers.length === 1 ? "The ticket tier here now is" : `The ${this.tiers.length} ticket tiers here now are`
            const ok = await confirmDialog({
                title: "Replace the ticket tiers?",
                message: `${count} replaced with the ones in ${button.dataset.setName}.`,
                confirmText: "Replace",
            })
            if (!ok) return
        }
        this.tiers = tiers.map(tier => ({ name: tier.name, price: tier.price, quantity: tier.quantity }))
        const names = this.tiers.map(tier => tier.name)
        this.discounts.forEach(d => {
            if (Array.isArray(d.tier_names)) d.tier_names = d.tier_names.filter(n => names.includes(n))
        })
        this.renderTiers()
        this.renderDiscounts()
        this.serialize()
    }

    removeTier(event) {
        const index = parseInt(event.currentTarget.dataset.index)
        const removed = this.tiers.splice(index, 1)[0]
        // Drop the removed tier from any discount that named it.
        if (removed) {
            this.discounts.forEach(d => {
                if (Array.isArray(d.tier_names)) {
                    d.tier_names = d.tier_names.filter(n => n !== removed.name)
                }
            })
        }
        this.renderTiers()
        this.renderDiscounts()
        this.serialize()
    }

    renderTiers() {
        this.syncOpenSales()
        if (!this.hasTierListTarget) return
        if (this.tiers.length === 0) {
            this.tierListTarget.innerHTML = this.emptyBox("No ticket tiers yet.", "Add the prices people can buy at.")
            return
        }
        const last = this.tiers.length - 1
        const quiet = "p-0.5 text-gray-400 hover:text-gray-700 disabled:opacity-30 disabled:hover:text-gray-400"
        this.tierListTarget.innerHTML = this.tiers.map((tier, index) => `
      <div data-tier-row data-index="${index}" class="flex items-center justify-between gap-3 p-4 bg-white rounded-xl border border-gray-200 shadow-sm"
           data-action="dragstart->contract-ticketing#tierDragStart dragover->contract-ticketing#tierDragOver drop->contract-ticketing#tierDrop dragend->contract-ticketing#tierDragEnd">
        <div class="flex items-center gap-2 min-w-0">
          <span class="flex items-center gap-0.5 shrink-0">
            <span class="cursor-grab text-gray-400 hover:text-gray-600 p-1" title="Drag to reorder" aria-hidden="true" data-action="mousedown->contract-ticketing#armTierDrag">${this.handleIcon()}</span>
            <span class="flex flex-col">
              <button type="button" class="${quiet}" aria-label="Move ${this.escape(tier.name)} up" data-action="click->contract-ticketing#moveTierUp" data-index="${index}" ${index === 0 ? "disabled" : ""}>${this.chevronIcon("M4.5 15.75l7.5-7.5 7.5 7.5")}</button>
              <button type="button" class="${quiet}" aria-label="Move ${this.escape(tier.name)} down" data-action="click->contract-ticketing#moveTierDown" data-index="${index}" ${index === last ? "disabled" : ""}>${this.chevronIcon("M19.5 8.25l-7.5 7.5-7.5-7.5")}</button>
            </span>
          </span>
          <span class="font-medium text-gray-900 min-w-0">${this.escape(tier.name)}${tier.quantity ? `<span class="font-normal text-gray-500"> · ${Number(tier.quantity)} seats</span>` : ""}</span>
        </div>
        <div class="flex items-center gap-3 shrink-0">
          <span class="font-semibold text-gray-900">$${Number(tier.price).toFixed(2)}</span>
          <button type="button" data-action="click->contract-ticketing#openTierModal" data-index="${index}" class="p-1 text-gray-400 hover:text-gray-700 hover:bg-gray-100 rounded-lg transition-colors" aria-label="Edit ${this.escape(tier.name)}">
            ${this.pencilIcon()}
          </button>
          <button type="button" data-action="click->contract-ticketing#removeTier" data-index="${index}" class="p-1 text-gray-400 hover:text-red-500 hover:bg-red-50 rounded-lg transition-colors" aria-label="Remove ${this.escape(tier.name)}">
            ${this.xIcon()}
          </button>
        </div>
      </div>
    `).join("")
    }

    // Sales can't open with nothing to sell: while there are no tiers the
    // switch is off and says why, and it goes back to what was chosen once
    // there is one.
    syncOpenSales() {
        if (!this.hasOpenSalesTarget) return
        const none = this.tiers.length === 0
        this.openSalesTarget.disabled = none
        this.openSalesTarget.checked = none ? false : this.openSalesWanted
        this.openSalesTarget.closest("label")?.classList.toggle("opacity-50", none)
        if (this.hasOpenSalesHintTarget) {
            const hint = this.openSalesHintTarget
            hint.textContent = none ? hint.dataset.withoutTiers : hint.dataset.withTiers
        }
    }

    // --- Discount codes ---------------------------------------------------

    openDiscountModal() {
        this.discountCodeTarget.value = ""
        this.discountAmountTarget.value = ""
        this.discountTypeTarget.value = "fixed"
        this.hideError(this.discountErrorTarget)
        this.setDiscountAppliesTo("all")
        this.renderDiscountTierChoices([])
        this.showModal(this.discountModalTarget)
        this.discountCodeTarget.focus()
    }

    closeDiscountModal() { this.hideModal(this.discountModalTarget) }

    // Show/hide the tier checkboxes as the applies-to choice changes.
    onDiscountAppliesToChange() {
        const specific = this.discountAppliesTo === "specific"
        this.discountTierWrapperTarget.classList.toggle("hidden", !specific)
    }

    addDiscount() {
        const code = this.discountCodeTarget.value.trim()
        const amount = parseFloat(this.discountAmountTarget.value)

        if (!code) return this.showError(this.discountErrorTarget, "Enter a code, like FRIENDS.")
        if (isNaN(amount) || amount <= 0) return this.showError(this.discountErrorTarget, "Enter how much comes off.")
        if (this.discounts.some(d => (d.code || "").toLowerCase() === code.toLowerCase())) {
            return this.showError(this.discountErrorTarget, "You already have that code.")
        }

        const appliesTo = this.discountAppliesTo
        const tierNames = appliesTo === "specific"
            ? Array.from(this.discountTiersTarget.querySelectorAll('input[type="checkbox"]:checked')).map(c => c.value)
            : []

        this.discounts.push({
            code,
            amount,
            amount_type: this.discountTypeTarget.value,
            applies_to: appliesTo,
            tier_names: tierNames
        })
        this.closeDiscountModal()
        this.renderDiscounts()
        this.serialize()
    }

    removeDiscount(event) {
        const index = parseInt(event.currentTarget.dataset.index)
        this.discounts.splice(index, 1)
        this.renderDiscounts()
        this.serialize()
    }

    renderDiscounts() {
        if (!this.hasDiscountListTarget) return
        if (this.discounts.length === 0) {
            this.discountListTarget.innerHTML = this.emptyBox("No discount codes.", "Add one if you want to offer a code at checkout.")
            return
        }
        this.discountListTarget.innerHTML = this.discounts.map((d, index) => {
            const off = d.amount_type === "percent" ? `${d.amount}% off` : `$${Number(d.amount).toFixed(2)} off`
            const scope = d.applies_to === "specific" && (d.tier_names || []).length
                ? (d.tier_names || []).join(", ")
                : "all tickets"
            return `
      <div class="flex items-center justify-between gap-3 p-4 bg-white rounded-xl border border-gray-200 shadow-sm">
        <div class="min-w-0">
          <div class="font-medium text-gray-900">${this.escape(d.code)}</div>
          <div class="text-sm text-gray-500">${off} · ${this.escape(scope)}</div>
        </div>
        <button type="button" data-action="click->contract-ticketing#removeDiscount" data-index="${index}" class="p-1 text-gray-400 hover:text-red-500 hover:bg-red-50 rounded-lg transition-colors" aria-label="Remove code">
          ${this.xIcon()}
        </button>
      </div>
    `
        }).join("")
    }

    renderDiscountTierChoices(selected) {
        if (!this.hasDiscountTiersTarget) return
        if (this.tiers.length === 0) {
            this.discountTiersTarget.innerHTML = `<p class="text-sm text-gray-500">Add ticket tiers first to limit a code to some of them.</p>`
            return
        }
        this.discountTiersTarget.innerHTML = this.tiers.map(tier => `
      <label class="flex items-center gap-2 py-1">
        <input type="checkbox" value="${this.escape(tier.name)}" ${selected.includes(tier.name) ? "checked" : ""}
               class="h-4 w-4 text-pink-600 border-gray-300 rounded focus:ring-pink-500 accent-pink-500">
        <span class="text-sm text-gray-900">${this.escape(tier.name)}</span>
      </label>
    `).join("")
    }

    get discountAppliesTo() {
        const checked = this.discountModalTarget.querySelector('input[name="discount_applies_to"]:checked')
        return checked ? checked.value : "all"
    }

    setDiscountAppliesTo(value) {
        const radio = this.discountModalTarget.querySelector(`input[name="discount_applies_to"][value="${value}"]`)
        if (radio) radio.checked = true
        this.discountTierWrapperTarget.classList.toggle("hidden", value !== "specific")
    }

    // --- Shared -----------------------------------------------------------

    toggleListing() { this.serialize() }

    serialize() {
        // Keep a single `discount` alongside `discounts` so older readers that
        // expect one code still see the first.
        const payload = {
            tiers: this.tiers,
            discounts: this.discounts,
            discount: this.discounts[0] || {}
        }
        // Only sent when the cards are on the page, so saving without them never
        // changes an answer someone else gave.
        if (this.hasCocoscoutModeTarget) {
            const picked = this.cocoscoutModeTargets.find(radio => radio.checked)
            payload.cocoscout = picked ? picked.value : "none"
            payload.list_on_cocoscout = payload.cocoscout !== "none"
            if (this.hasTicketsUrlTarget) payload.tickets_url = this.ticketsUrlTarget.value.trim()
        } else if (this.hasListOnCocoscoutTarget) {
            payload.list_on_cocoscout = this.listOnCocoscoutTarget.checked
        } else if (this.existingValue) {
            for (const key of ["cocoscout", "list_on_cocoscout", "tickets_url"]) {
                if (this.existingValue[key] !== undefined) payload[key] = this.existingValue[key]
            }
        }
        this.ticketingJsonTarget.value = JSON.stringify(payload)
    }

    emptyBox(title, hint) {
        return `
      <div class="text-center py-8 bg-gray-50 rounded-xl border-2 border-dashed border-gray-200">
        <p class="text-gray-500 text-sm">${title}</p>
        <p class="text-gray-400 text-xs mt-1">${hint}</p>
      </div>
    `
    }

    handleIcon() {
        return `<svg class="w-4 h-4" fill="currentColor" viewBox="0 0 20 20"><path d="M7 4a1.5 1.5 0 11-3 0 1.5 1.5 0 013 0zm0 6a1.5 1.5 0 11-3 0 1.5 1.5 0 013 0zm0 6a1.5 1.5 0 11-3 0 1.5 1.5 0 013 0zm9-12a1.5 1.5 0 11-3 0 1.5 1.5 0 013 0zm0 6a1.5 1.5 0 11-3 0 1.5 1.5 0 013 0zm0 6a1.5 1.5 0 11-3 0 1.5 1.5 0 013 0z"/></svg>`
    }

    chevronIcon(path) {
        return `<svg class="w-3.5 h-3.5" fill="none" stroke="currentColor" stroke-width="2" viewBox="0 0 24 24" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" d="${path}"/></svg>`
    }

    pencilIcon() {
        return `<svg class="w-5 h-5" fill="none" stroke="currentColor" stroke-width="1.5" viewBox="0 0 24 24" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" d="m16.862 4.487 1.687-1.688a1.875 1.875 0 1 1 2.652 2.652L6.832 19.82a4.5 4.5 0 0 1-1.897 1.13l-2.685.8.8-2.685a4.5 4.5 0 0 1 1.13-1.897L16.863 4.487Zm0 0L19.5 7.125"/></svg>`
    }

    xIcon() {
        return `<svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" /></svg>`
    }

    showModal(el) { el.classList.remove("hidden"); document.body.classList.add("overflow-hidden") }
    hideModal(el) { el.classList.add("hidden"); document.body.classList.remove("overflow-hidden") }
    showError(el, msg) { el.textContent = msg; el.classList.remove("hidden") }
    hideError(el) { el.classList.add("hidden") }

    escape(str) {
        const div = document.createElement("div")
        div.textContent = str
        return div.innerHTML
    }
}
