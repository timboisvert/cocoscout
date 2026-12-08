import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = [
        // The link to where they sell, shown only when they sell
        "theySellLink",
        "description", "amount", "direction", "dueDate", "list", "paymentsJson", "structureJson", "configJson",
        "summary", "summaryDetails", "totalIncoming", "totalOutgoing", "netAmount",
        // Flat fee targets
        "flatFeeConfig", "flatFeeAmount", "flatFeeAmountLabel", "flatFeeDirection", "flatFeeDeposit",
        "flatFeeDepositConfig", "flatFeeDepositAmount", "flatFeeDepositPercent", "flatFeeDepositDue", "flatFeeFinalDue",
        "flatFeeTicketRevenueHint", "flatFeeDepositSection", "flatFeeFinalDueConfig",
        // Ticket-revenue-minus-fee: how the fee is priced and how often we settle
        "flatFeeBasis", "flatFeeBasisConfig", "flatFeeSettlement", "flatFeeSettlementConfig",
        // Per event targets
        "perEventConfig", "perEventAmount", "perEventCount", "perEventDirection", "perEventTiming",
        "perEventUpfrontConfig", "perEventUpfrontDue", "perEventTotal", "perEventCountDisplay", "perEventAmountDisplay",
        "perEventTermsConfig", "perEventDiscount", "perEventDiscountConfig", "perEventDiscountPercent", "perEventTerms",
        "perEventTermsDaysConfig", "perEventTermsDays", "perEventTermsDaysLabel",
        // Per event, paid in a few payments (ContractPaymentPlan)
        "perEventPlanConfig", "perEventPlanRows", "perEventPlanError", "perEventPlanTotal",
        // Structure buttons
        "flatFeeBtn", "perEventBtn", "revenueShareBtn", "minusFeeBtn",
        // Tickets minus our fee is a flat fee underneath: its own card, with
        // the flat fee's direction question put away
        "flatFeeDirectionRow", "flatFeeTitle",
        // Revenue share targets
        "revenueShareConfig", "revenueSource", "revenueOurShare", "revenueTheirShare",
        "revenueGuarantee", "revenueGuaranteeConfig", "revenueGuaranteeAmount", "revenueGuaranteeScope", "revenueGuaranteeLabel", "revenueGuaranteeHelp", "revenueSettlement",
        // Custom targets
        "customConfig",
        // Ticketing (folded into the deal, shown only when we sell)
        "nextButton", "paymentModal", "paymentModalError"
    ]
    static values = {
        existing: Array,
        existingStructure: { type: String, default: "flat_fee" },
        existingConfig: { type: Object, default: {} },
        bookings: { type: Array, default: [] },
        bookingsCount: Number,
        // [[starts_at, event_type, hours, own price], ...] — so event types
        // with their own rate can leave the deal (see onEventRatesChange), and
        // a deal paid in a few payments can add up what they split.
        bookingTypes: { type: Array, default: [] }
    }

    connect() {
        this.syncTheySellLink()
        this.payments = this.existingValue || []
        this.currentStructure = this.existingStructureValue || "flat_fee"
        // Custom is gone as a choice; treat any leftover as a flat fee.
        if (this.currentStructure === "custom") this.currentStructure = "flat_fee"
        this.eventCount = this.bookingsCountValue || 0
        this.bookingDates = this.bookingsValue || []
        // The payments of a deal paid in a few: [{ percent, due_date }].
        this.planRows = this.restoredPlanRows(this.existingConfigValue || {})
        // Leave out any kind of event that already carries its own rate.
        this.applyEventRates()

        // Payments added by hand live separately from the ones the deal
        // generates, so editing the deal never wipes them out.
        this.extraPayments = (this.existingValue || []).filter((p) => p.extra)

        // Restore saved config first
        this.restoreConfig(this.existingConfigValue || {})

        // Default the flat-fee due date to the LAST event: a single settlement
        // covering the whole run can't come due before the run has run.
        if (this.hasFlatFeeFinalDueTarget && !this.flatFeeFinalDueTarget.value && this.bookingDates.length > 0) {
            this.flatFeeFinalDueTarget.value = this.bookingDates[this.bookingDates.length - 1].split("T")[0]
        }

        this.syncPerEventTimingPanels()
        if (this.planOn && this.planRows.length === 0) this.planRows = this.defaultPlanRows()
        this.renderPlanRows()

        // Initialize UI with saved structure
        this.updateStructureButtons()
        this.showConfigPanel(this.currentStructure)

        // Cards first, so the list and totals read the restored answers.
        this.syncChoiceCards()
        // A brand-new contract skips restoreConfig (nothing saved yet), so settle
        // the flat-fee blocks here too rather than only on the restore path.
        this.refreshFlatFeeUi()
        // Revenue share needs tickets — gate it before the first render (a brand-new
        // contract starts on "No tickets", so it should start disabled).
        this.syncRevenueShareAvailability()
        this.updateSummary()
        this.updateNextLabel()
    }

    // The radio-card groups mirror their selection into a hidden input, so the
    // rest of this controller keeps reading and writing a plain `.value` and
    // doesn't care that these are cards rather than a <select>.
    // "Other events on this contract": a non-ticketed type set to its own rate
    // leaves the deal, so the deal's dates and per-event count drop it. Also
    // shows/hides each row's rate fields and the "take it out of their share"
    // choice (only for money they owe us).
    onEventRatesChange() {
        this.applyEventRates()
        this.refreshFlatFeeUi()
        this.updatePerEventTotal()
        this.updatePlanAmounts()
        this.updateSummary()
    }

    applyEventRates() {
        const ownTypes = []
        this.element.querySelectorAll("[data-event-rate-row]").forEach(row => {
            const own = row.querySelector("input[type=radio][value=own]")?.checked
            if (own) ownTypes.push(row.dataset.eventType)
            row.querySelector("[data-event-rate-fields]")?.classList.toggle("hidden", !own)
            const direction = row.querySelector("[data-event-rate-direction]")?.value
            row.querySelector("[data-event-rate-settlement]")?.classList.toggle("hidden", direction === "outgoing")
            // Paying it ahead needs payments to pay it in.
            const prepaid = row.querySelector("[data-event-rate-prepaid]")
            if (prepaid) {
                const offered = this.planOn && this.perEventDirectionValue === "incoming"
                prepaid.classList.toggle("hidden", !offered)
                const radio = prepaid.querySelector("input[type=radio]")
                if (!offered && radio?.checked) {
                    const direct = row.querySelector("input[type=radio][value=direct][name$='[settlement]']")
                    if (direct) direct.checked = true
                }
            }
        })
        const pairs = this.bookingTypesValue || []
        if (pairs.length === 0) return

        this.bookingDates = pairs.filter(([, type]) => !ownTypes.includes(type)).map(([date]) => date)
        this.eventCount = this.bookingDates.length
        if (this.hasPerEventCountTarget) this.perEventCountTarget.textContent = this.eventCount
    }

    onChoiceChange(event) {
        const group = event.target.closest("[data-choice-group]")
        if (!group) return
        const hidden = group.querySelector('input[type="hidden"]')
        if (hidden) hidden.value = event.target.value
        // Every choice card feeds the deal (settlement timing, guarantee on/off,
        // deposit, discount, direction…), so re-render the generated preview. This
        // runs before any card-specific action (it's first in the action list), so
        // the hidden value the preview reads is already current.
        this.updateSummary()
    }

    // The reverse: after restoring saved config (which writes the hidden
    // inputs), check the card that matches.
    syncChoiceCards() {
        this.element.querySelectorAll("[data-choice-group]").forEach((group) => {
            const hidden = group.querySelector('input[type="hidden"]')
            if (!hidden) return
            const radio = group.querySelector(`input[type="radio"][value="${CSS.escape(hidden.value)}"]`)
            if (radio) radio.checked = true
        })

        // Panels revealed by a yes/no group have to match the restored answer.
        if (this.hasFlatFeeDepositConfigTarget) {
            this.flatFeeDepositConfigTarget.classList.toggle("hidden", !this.depositOn)
        }
        if (this.hasPerEventDiscountConfigTarget) {
            this.perEventDiscountConfigTarget.classList.toggle("hidden", !this.volumeDiscountOn)
        }
        if (this.hasRevenueGuaranteeConfigTarget) {
            this.revenueGuaranteeConfigTarget.classList.toggle("hidden", !this.guaranteeOn)
        }
    }

    // --- The add-a-payment modal ------------------------------------------

    openPaymentModal() {
        if (!this.hasPaymentModalTarget) return
        this.hidePaymentModalError()
        this.paymentModalTarget.classList.remove("hidden")
        document.body.classList.add("overflow-hidden")
        if (this.hasDescriptionTarget) this.descriptionTarget.focus()
    }

    closePaymentModal() {
        if (!this.hasPaymentModalTarget) return
        this.paymentModalTarget.classList.add("hidden")
        document.body.classList.remove("overflow-hidden")
    }

    showPaymentModalError(message) {
        if (!this.hasPaymentModalErrorTarget) return
        this.paymentModalErrorTarget.textContent = message
        this.paymentModalErrorTarget.classList.remove("hidden")
    }

    hidePaymentModalError() {
        if (!this.hasPaymentModalErrorTarget) return
        this.paymentModalErrorTarget.classList.add("hidden")
    }

    // Ticketing is its own step, and only when WE sell — so what comes next
    // changes with this answer. Keep the button honest about where it goes.
    onWhoSellsChange() {
        this.syncTheySellLink()
        this.updateNextLabel()
        this.syncRevenueShareAvailability()
        // Who holds the ticket money flips the revenue-share direction and can
        // change the structure, so re-render the generated preview + totals.
        this.updateSummary()
    }

    // "Where people buy" only matters when they sell the tickets.
    syncTheySellLink() {
        if (!this.hasTheySellLinkTarget) return
        this.theySellLinkTarget.classList.toggle("hidden", this.whoSellsTickets !== "contractor")
    }

    updateNextLabel() {
        if (!this.hasNextButtonTarget || "fixedLabel" in this.nextButtonTarget.dataset) return
        const button = this.nextButtonTarget.querySelector("button")
        if (!button) return
        const weSell = this.whoSellsTickets === "org"
        button.textContent = weSell ? "Next: Ticketing" : "Next: Services"
    }

    // "org" (we sell + hold the money), "contractor" (they sell), or "" (no tickets).
    // The Tickets step holds the question now; this page carries its answer.
    get whoSellsTickets() {
        const field = this.element.querySelector('input[name="who_sells_tickets"]')
        return field ? field.value : ""
    }

    // Revenue share splits ticket revenue, so it only makes sense when tickets are
    // sold. With "No tickets", disable that option and fall back to the default
    // Flat Fee if it was selected. Per Event stays available (a set charge either way).
    syncRevenueShareAvailability() {
        const ticketsSold = this.whoSellsTickets !== ""

        if (this.hasRevenueShareBtnTarget) {
            const btn = this.revenueShareBtnTarget
            btn.disabled = !ticketsSold
            btn.classList.toggle("opacity-40", !ticketsSold)
            btn.classList.toggle("cursor-not-allowed", !ticketsSold)
            btn.classList.toggle("pointer-events-none", !ticketsSold)
            btn.title = ticketsSold ? "" : "Revenue share needs tickets — choose who sells them above."
        }

        if (!ticketsSold && this.currentStructure === "revenue_share") {
            this.currentStructure = "flat_fee"
            this.updateStructureJson()
            this.updateStructureButtons()
            this.showConfigPanel("flat_fee")
        }

        // Tickets minus our fee needs us selling them: a deal left on it after
        // the Tickets answer changed goes back to a plain flat fee.
        if (this.whoSellsTickets !== "org" && this.currentCard === "minus_fee" && this.hasFlatFeeDirectionTarget) {
            this.flatFeeDirectionTarget.value = "incoming"
            this.syncChoiceCards()
            this.updateStructureButtons()
            this.refreshFlatFeeUi()
        }
    }

    // Who holds the ticket money decides how a revenue share settles: if we sell,
    // we hold all of it and pay them THEIR share (outgoing); if they sell, they pay
    // us OUR share (incoming).
    revenueShareSettlement(ourShare) {
        if (this.whoSellsTickets === "org") {
            return { share: Math.max(0, 100 - ourShare), direction: "outgoing", recipient: "them" }
        }
        return { share: ourShare, direction: "incoming", recipient: "us" }
    }

    restoreConfig(config) {
        if (!config || Object.keys(config).length === 0) return

        // Restore flat fee config
        if (this.hasFlatFeeAmountTarget && config.flat_fee_amount) {
            this.flatFeeAmountTarget.value = config.flat_fee_amount
        }
        if (this.hasFlatFeeDirectionTarget && config.flat_fee_direction) {
            this.flatFeeDirectionTarget.value = config.flat_fee_direction
        }
        if (this.hasFlatFeeBasisTarget && config.flat_fee_basis) {
            this.flatFeeBasisTarget.value = config.flat_fee_basis
        }
        if (this.hasFlatFeeSettlementTarget && config.flat_fee_settlement) {
            this.flatFeeSettlementTarget.value = config.flat_fee_settlement
        }
        // Hint, labels and which blocks are visible all follow from the three
        // answers above, so settle them in one place once they're restored.
        this.refreshFlatFeeUi()
        if (this.hasFlatFeeDepositTarget && config.flat_fee_has_deposit) {
            this.flatFeeDepositTarget.value = config.flat_fee_has_deposit ? "yes" : "no"
            if (this.hasFlatFeeDepositConfigTarget) {
                this.flatFeeDepositConfigTarget.classList.toggle("hidden", !config.flat_fee_has_deposit)
            }
        }
        if (this.hasFlatFeeDepositAmountTarget && config.flat_fee_deposit_amount) {
            this.flatFeeDepositAmountTarget.value = config.flat_fee_deposit_amount
        }
        if (this.hasFlatFeeDepositPercentTarget && config.flat_fee_deposit_percent) {
            this.flatFeeDepositPercentTarget.value = config.flat_fee_deposit_percent
        }
        if (this.hasFlatFeeDepositDueTarget && config.flat_fee_deposit_due) {
            this.flatFeeDepositDueTarget.value = config.flat_fee_deposit_due
        }
        if (this.hasFlatFeeFinalDueTarget && config.flat_fee_final_due) {
            this.flatFeeFinalDueTarget.value = config.flat_fee_final_due
        }

        // Restore per event config
        if (this.hasPerEventAmountTarget && config.per_event_amount) {
            this.perEventAmountTarget.value = config.per_event_amount
        }
        if (this.hasPerEventDirectionTarget && config.per_event_direction) {
            this.perEventDirectionTarget.value = config.per_event_direction
        }
        if (this.hasPerEventTimingTarget && config.per_event_timing) {
            this.perEventTimingTarget.value = config.per_event_timing
        }
        if (this.hasPerEventTermsTarget && config.per_event_terms) {
            this.perEventTermsTarget.value = config.per_event_terms
        }
        if (this.hasPerEventTermsDaysTarget && config.per_event_terms_days) {
            this.perEventTermsDaysTarget.value = config.per_event_terms_days
        }
        if (this.hasPerEventTermsDaysLabelTarget && config.per_event_terms) {
            if (config.per_event_terms === "before") {
                this.perEventTermsDaysLabelTarget.textContent = "Days before event"
            } else if (config.per_event_terms === "after") {
                this.perEventTermsDaysLabelTarget.textContent = "Days after event"
            }
        }
        if (this.hasPerEventUpfrontDueTarget && config.per_event_upfront_due) {
            this.perEventUpfrontDueTarget.value = config.per_event_upfront_due
        }
        if (this.hasPerEventDiscountTarget && config.per_event_has_discount) {
            this.perEventDiscountTarget.value = config.per_event_has_discount ? "yes" : "no"
            if (this.hasPerEventDiscountConfigTarget) {
                this.perEventDiscountConfigTarget.classList.toggle("hidden", !config.per_event_has_discount)
            }
        }
        if (this.hasPerEventDiscountPercentTarget && config.per_event_discount_percent) {
            this.perEventDiscountPercentTarget.value = config.per_event_discount_percent
        }

        // Restore revenue share config
        // Two choices; the old "Everything" card reads as tickets and products,
        // and every other old card as tickets only (as Contract does).
        if (this.hasRevenueSourceTarget && config.revenue_source) {
            this.revenueSourceTarget.value = ["tickets_and_products", "total_revenue"].includes(config.revenue_source) ? "tickets_and_products" : "ticket_sales"
        }
        if (this.hasRevenueOurShareTarget && config.revenue_our_share) {
            this.revenueOurShareTarget.value = config.revenue_our_share
        }
        if (this.hasRevenueTheirShareTarget && config.revenue_their_share) {
            this.revenueTheirShareTarget.value = config.revenue_their_share
        }
        if (this.hasRevenueGuaranteeTarget && config.revenue_has_guarantee) {
            this.revenueGuaranteeTarget.value = config.revenue_has_guarantee ? "yes" : "no"
            if (this.hasRevenueGuaranteeConfigTarget) {
                this.revenueGuaranteeConfigTarget.classList.toggle("hidden", !config.revenue_has_guarantee)
            }
        }
        if (this.hasRevenueGuaranteeAmountTarget && config.revenue_guarantee_amount) {
            this.revenueGuaranteeAmountTarget.value = config.revenue_guarantee_amount
        }
        if (this.hasRevenueGuaranteeScopeTarget && config.revenue_guarantee_scope) {
            this.revenueGuaranteeScopeTarget.value = config.revenue_guarantee_scope
        }
        this.updateGuaranteeWords()
        if (this.hasRevenueSettlementTarget && config.revenue_settlement) {
            this.revenueSettlementTarget.value = config.revenue_settlement
        }

        // The timing's panels follow the restored timing and terms.
        this.syncPerEventTimingPanels()

        // Update per-event total display
        this.updatePerEventTotal()
    }

    collectConfig() {
        return {
            // Flat fee config
            flat_fee_amount: this.hasFlatFeeAmountTarget ? this.flatFeeAmountTarget.value : "",
            flat_fee_direction: this.hasFlatFeeDirectionTarget ? this.flatFeeDirectionTarget.value : "incoming",
            flat_fee_basis: this.flatFeeBasisValue,
            flat_fee_settlement: this.flatFeeSettlementValue,
            flat_fee_has_deposit: this.depositOn,
            flat_fee_deposit_amount: this.hasFlatFeeDepositAmountTarget ? this.flatFeeDepositAmountTarget.value : "",
            flat_fee_deposit_percent: this.hasFlatFeeDepositPercentTarget ? this.flatFeeDepositPercentTarget.value : "",
            flat_fee_deposit_due: this.hasFlatFeeDepositDueTarget ? this.flatFeeDepositDueTarget.value : "",
            flat_fee_final_due: this.hasFlatFeeFinalDueTarget ? this.flatFeeFinalDueTarget.value : "",

            // Per event config
            per_event_amount: this.hasPerEventAmountTarget ? this.perEventAmountTarget.value : "",
            per_event_direction: this.hasPerEventDirectionTarget ? this.perEventDirectionTarget.value : "incoming",
            per_event_timing: this.hasPerEventTimingTarget ? this.perEventTimingTarget.value : "per_event",
            per_event_terms: this.hasPerEventTermsTarget ? this.perEventTermsTarget.value : "same_day",
            per_event_terms_days: this.hasPerEventTermsDaysTarget ? this.perEventTermsDaysTarget.value : "7",
            per_event_upfront_due: this.hasPerEventUpfrontDueTarget ? this.perEventUpfrontDueTarget.value : "",
            per_event_installments: this.planParts().map(({ percent, due_date }) => ({ percent, due_date })),
            per_event_has_discount: this.volumeDiscountOn,
            per_event_discount_percent: this.hasPerEventDiscountPercentTarget ? this.perEventDiscountPercentTarget.value : "",

            // Revenue share config
            revenue_source: this.hasRevenueSourceTarget ? this.revenueSourceTarget.value : "ticket_sales",
            revenue_our_share: this.hasRevenueOurShareTarget ? this.revenueOurShareTarget.value : "50",
            revenue_their_share: this.hasRevenueTheirShareTarget ? this.revenueTheirShareTarget.value : "50",
            revenue_has_guarantee: this.guaranteeOn,
            revenue_guarantee_amount: this.hasRevenueGuaranteeAmountTarget ? this.revenueGuaranteeAmountTarget.value : "",
            revenue_guarantee_scope: this.guaranteeScope,
            revenue_settlement: this.hasRevenueSettlementTarget ? this.revenueSettlementTarget.value : "after_event"
        }
    }

    // Four cards, three stored structures: "Tickets Minus Fee" is a flat fee
    // whose direction is ticket_revenue_minus_fee, so every reader of the
    // deal keeps working. Picking Flat Fee from it goes back to "They pay us".
    selectStructureBtn(event) {
        const card = event.currentTarget.dataset.structure
        const minusFee = card === "minus_fee"
        this.currentStructure = minusFee ? "flat_fee" : card
        if (this.hasFlatFeeDirectionTarget) {
            if (minusFee) {
                this.flatFeeDirectionTarget.value = "ticket_revenue_minus_fee"
            } else if (card === "flat_fee" && this.flatFeeIsMinusFee) {
                this.flatFeeDirectionTarget.value = "incoming"
                this.syncChoiceCards()
            }
        }
        this.updateStructureJson()
        this.updateStructureButtons()
        this.showConfigPanel(this.currentStructure)
        this.refreshFlatFeeUi()
        this.applyEventRates()
        this.updateSummary()
    }

    // Which of the four cards the stored deal is.
    get currentCard() {
        return this.currentStructure === "flat_fee" && this.flatFeeIsMinusFee ? "minus_fee" : this.currentStructure
    }

    updateStructureButtons() {
        const activeClasses = "bg-pink-500 text-white border-pink-500"
        const inactiveClasses = "bg-white text-gray-700 border-gray-300 hover:border-pink-400"

        const buttons = [
            { target: "flatFeeBtn", structure: "flat_fee" },
            { target: "perEventBtn", structure: "per_event" },
            { target: "revenueShareBtn", structure: "revenue_share" },
            { target: "minusFeeBtn", structure: "minus_fee" }
        ]

        buttons.forEach(({ target, structure }) => {
            const btn = this[`has${target.charAt(0).toUpperCase() + target.slice(1)}Target`] ? this[`${target}Target`] : null
            if (btn) {
                btn.className = btn.className.replace(/bg-pink-500|bg-white|text-white|text-gray-700|border-pink-500|border-gray-300|hover:border-pink-400/g, '').trim()
                if (this.currentCard === structure) {
                    btn.classList.add(...activeClasses.split(' '))
                } else {
                    btn.classList.add(...inactiveClasses.split(' '))
                }
            }
        })
    }

    showConfigPanel(structure) {
        // Hide all config panels
        if (this.hasFlatFeeConfigTarget) this.flatFeeConfigTarget.classList.add("hidden")
        if (this.hasPerEventConfigTarget) this.perEventConfigTarget.classList.add("hidden")
        if (this.hasRevenueShareConfigTarget) this.revenueShareConfigTarget.classList.add("hidden")
        if (this.hasCustomConfigTarget) this.customConfigTarget.classList.add("hidden")

        // Show selected config panel
        switch (structure) {
            case "flat_fee":
                if (this.hasFlatFeeConfigTarget) this.flatFeeConfigTarget.classList.remove("hidden")
                break
            case "per_event":
                if (this.hasPerEventConfigTarget) this.perEventConfigTarget.classList.remove("hidden")
                break
            case "revenue_share":
                if (this.hasRevenueShareConfigTarget) this.revenueShareConfigTarget.classList.remove("hidden")
                break
            case "custom":
                if (this.hasCustomConfigTarget) this.customConfigTarget.classList.remove("hidden")
                break
        }
    }

    selectStructure(event) {
        this.currentStructure = event.target.value
        this.updateStructureJson()

        // Hide all config panels
        if (this.hasFlatFeeConfigTarget) this.flatFeeConfigTarget.classList.add("hidden")
        if (this.hasPerEventConfigTarget) this.perEventConfigTarget.classList.add("hidden")
        if (this.hasRevenueShareConfigTarget) this.revenueShareConfigTarget.classList.add("hidden")
        if (this.hasCustomConfigTarget) this.customConfigTarget.classList.add("hidden")

        // Show selected config panel
        switch (this.currentStructure) {
            case "flat_fee":
                if (this.hasFlatFeeConfigTarget) this.flatFeeConfigTarget.classList.remove("hidden")
                break
            case "per_event":
                if (this.hasPerEventConfigTarget) this.perEventConfigTarget.classList.remove("hidden")
                break
            case "revenue_share":
                if (this.hasRevenueShareConfigTarget) this.revenueShareConfigTarget.classList.remove("hidden")
                break
            case "custom":
                if (this.hasCustomConfigTarget) this.customConfigTarget.classList.remove("hidden")
                break
        }

        // Update summary when structure changes
        this.updateSummaryFromConfig()
    }

    toggleDeposit(event) {
        if (this.hasFlatFeeDepositConfigTarget) {
            this.flatFeeDepositConfigTarget.classList.toggle("hidden", event.target.value !== "yes")
        }
        this.updateSummaryFromConfig()
    }

    get depositOn() {
        return this.hasFlatFeeDepositTarget && this.flatFeeDepositTarget.value === "yes"
    }

    onFlatFeeDirectionChange() {
        this.refreshFlatFeeUi()
        this.updateSummaryFromConfig()
    }

    onFlatFeeBasisChange() {
        this.refreshFlatFeeUi()
        this.updateSummaryFromConfig()
    }

    onFlatFeeSettlementChange() {
        this.refreshFlatFeeUi()
        this.updateSummaryFromConfig()
    }

    get flatFeeIsMinusFee() {
        const direction = this.hasFlatFeeDirectionTarget ? this.flatFeeDirectionTarget.value : "incoming"
        return direction === "ticket_revenue_minus_fee"
    }

    get flatFeeBasisValue() {
        return this.hasFlatFeeBasisTarget ? this.flatFeeBasisTarget.value : "per_show"
    }

    get flatFeeSettlementValue() {
        return this.hasFlatFeeSettlementTarget ? this.flatFeeSettlementTarget.value : "once"
    }

    // The fee this deal deducts for a single show. A per-show price is already
    // that; a whole-run total is spread across the booked dates, which is what
    // lets one settlement cover a week and still add up to the agreed total.
    flatFeePerShow(flatAmount) {
        if (this.flatFeeBasisValue === "per_show") return flatAmount

        const count = this.bookingDates.length || this.eventCount || 0
        return count > 0 ? flatAmount / count : 0
    }

    // Only the minus-fee direction prices per show and settles on a cadence;
    // the deposit and the single due date belong to the other two.
    refreshFlatFeeUi() {
        const isTicketRevenue = this.flatFeeIsMinusFee
        const perShow = isTicketRevenue && this.flatFeeBasisValue === "per_show"
        const settlesOnce = !isTicketRevenue || this.flatFeeSettlementValue === "once"

        if (this.hasFlatFeeTicketRevenueHintTarget) {
            this.flatFeeTicketRevenueHintTarget.classList.toggle("hidden", !isTicketRevenue)
        }
        // Its own card answers which way the money goes, so the question goes.
        if (this.hasFlatFeeDirectionRowTarget) {
            this.flatFeeDirectionRowTarget.classList.toggle("hidden", isTicketRevenue)
        }
        if (this.hasFlatFeeTitleTarget) {
            this.flatFeeTitleTarget.textContent = isTicketRevenue ? "Tickets Minus Fee Details" : "Flat Fee Details"
        }
        if (this.hasFlatFeeBasisConfigTarget) {
            this.flatFeeBasisConfigTarget.classList.toggle("hidden", !isTicketRevenue)
        }
        if (this.hasFlatFeeSettlementConfigTarget) {
            this.flatFeeSettlementConfigTarget.classList.toggle("hidden", !isTicketRevenue)
        }
        // A deposit makes no sense when they're the ones being paid out.
        if (this.hasFlatFeeDepositSectionTarget) {
            this.flatFeeDepositSectionTarget.classList.toggle("hidden", isTicketRevenue)
        }
        // Settling on a cadence takes its due dates from the booked shows.
        if (this.hasFlatFeeFinalDueConfigTarget) {
            this.flatFeeFinalDueConfigTarget.classList.toggle("hidden", !settlesOnce)
        }
        if (this.hasFlatFeeAmountLabelTarget) {
            this.flatFeeAmountLabelTarget.textContent = !isTicketRevenue
                ? "Total Contract Amount"
                : perShow
                    ? "Our Fee Per Show (Deduction from Ticket Revenue)"
                    : "Our Fee for the Whole Run (Deduction from Ticket Revenue)"
        }
    }

    toggleVolumeDiscount(event) {
        if (this.hasPerEventDiscountConfigTarget) {
            this.perEventDiscountConfigTarget.classList.toggle("hidden", event.target.value !== "yes")
        }
        this.updateSummaryFromConfig()
    }

    toggleGuarantee(event) {
        if (this.hasRevenueGuaranteeConfigTarget) {
            this.revenueGuaranteeConfigTarget.classList.toggle("hidden", event.target.value !== "yes")
        }
    }

    // Both are yes/no card groups mirroring into a hidden input.
    get volumeDiscountOn() {
        return this.hasPerEventDiscountTarget && this.perEventDiscountTarget.value === "yes"
    }

    // Per show or for the whole run (ContractRevenueGuarantee).
    get guaranteeScope() {
        return this.hasRevenueGuaranteeScopeTarget && this.revenueGuaranteeScopeTarget.value === "run" ? "run" : "per_show"
    }

    get guaranteeAmount() {
        return parseFloat(this.hasRevenueGuaranteeAmountTarget ? this.revenueGuaranteeAmountTarget.value : 0) || 0
    }

    money(amount) {
        const cents = Number(amount) % 1 === 0 ? 0 : 2
        return "$" + Number(amount).toLocaleString("en-US", { minimumFractionDigits: cents, maximumFractionDigits: 2 })
    }

    // The minimum's label and the line under it say what it comes to.
    updateGuaranteeWords() {
        if (!this.hasRevenueGuaranteeLabelTarget) return

        const run = this.guaranteeScope === "run"
        const amount = this.guaranteeAmount
        const dates = this.bookingDates.length
        this.revenueGuaranteeLabelTarget.textContent = run ? "Guaranteed minimum for the run" : "Guaranteed minimum per show"
        if (!this.hasRevenueGuaranteeHelpTarget) return

        let words
        if (run) {
            const across = dates > 1 ? " from all " + dates + " dates" : ""
            words = amount > 0
                ? "After the last date, their shares" + across + " are added up. If they come to less than " + this.money(amount) + ", we pay the difference."
                : "After the last date, their shares are added up. If they come to less than the minimum, we pay the difference."
        } else {
            words = amount > 0 && dates > 1
                ? "Each of the " + dates + " dates pays them at least " + this.money(amount) + ", so at least " + this.money(amount * dates) + " across the run."
                : "Every date pays them at least this, even if their share that night is less."
        }
        this.revenueGuaranteeHelpTarget.textContent = words
    }

    get guaranteeOn() {
        return this.hasRevenueGuaranteeTarget && this.revenueGuaranteeTarget.value === "yes"
    }

    toggleUpfrontPayment() {
        this.syncPerEventTimingPanels()
        if (this.planOn && this.planRows.length === 0) {
            this.planRows = this.defaultPlanRows()
            this.renderPlanRows()
        }
        // Paying the rehearsals ahead is offered only with a few payments.
        this.applyEventRates()
        this.updatePerEventTotal()
        this.updatePlanAmounts()
        this.updateSummary()
    }

    // Which of the timing's own panels shows: the upfront due date, the
    // payments of a deal paid in a few, or when each event's is due.
    syncPerEventTimingPanels() {
        const timing = this.hasPerEventTimingTarget ? this.perEventTimingTarget.value : "per_event"
        const byEvent = timing !== "upfront" && timing !== "installments"

        if (this.hasPerEventUpfrontConfigTarget) {
            this.perEventUpfrontConfigTarget.classList.toggle("hidden", timing !== "upfront")
        }
        if (this.hasPerEventPlanConfigTarget) {
            this.perEventPlanConfigTarget.classList.toggle("hidden", timing !== "installments")
        }
        if (this.hasPerEventTermsConfigTarget) {
            this.perEventTermsConfigTarget.classList.toggle("hidden", !byEvent)
        }
        if (this.hasPerEventTermsDaysConfigTarget) {
            // The "days before/after event" field belongs to the terms choice, not
            // the timing one: only for event by event AND before/after terms.
            const terms = this.hasPerEventTermsTarget ? this.perEventTermsTarget.value : ""
            const showDays = byEvent && (terms === "before" || terms === "after")
            this.perEventTermsDaysConfigTarget.classList.toggle("hidden", !showDays)

            if (showDays && this.hasPerEventTermsDaysLabelTarget) {
                this.perEventTermsDaysLabelTarget.textContent = terms === "before" ? "Days before event" : "Days after event"
            }
        }
    }

    // --- Paid in a few payments -------------------------------------------
    // Each payment is a percent of everything the dates come to, due on its
    // own date. The last takes whatever is left, so they always add up to
    // all of it (ContractPaymentPlan works the real amounts out again when
    // the deal is saved, with each date's own price).

    get planOn() {
        return this.currentStructure === "per_event" && this.hasPerEventTimingTarget && this.perEventTimingTarget.value === "installments"
    }

    get perEventDirectionValue() {
        return this.hasPerEventDirectionTarget ? this.perEventDirectionTarget.value : "incoming"
    }

    restoredPlanRows(config) {
        return (Array.isArray(config.per_event_installments) ? config.per_event_installments : [])
            .filter((row) => row && row.due_date)
            .map((row) => ({ percent: parseFloat(row.percent) || 0, due_date: row.due_date }))
    }

    // Half now, half a week before the first date.
    defaultPlanRows() {
        const today = this.formatDateForInput(new Date())
        const rows = [ { percent: 50, due_date: today } ]
        const dates = (this.bookingTypesValue || []).map(([ date ]) => date).concat(this.bookingDates).sort()
        if (dates.length > 0) {
            const before = this.bookingCalendarDate(dates[0])
            before.setDate(before.getDate() - 7)
            const second = this.formatDateForInput(before)
            rows.push({ percent: 50, due_date: second > today ? second : today })
        } else {
            rows.push({ percent: 50, due_date: today })
        }
        return rows
    }

    // The rows as they'll be saved: the last one's percent is what the
    // others leave.
    planParts() {
        let left = 100
        return this.planRows.map((row, index) => {
            const last = index === this.planRows.length - 1
            const percent = last ? left : Math.min(Math.max(parseFloat(row.percent) || 0, 0), left)
            left = Math.round((left - percent) * 100) / 100
            return { percent: Math.round(percent * 100) / 100, due_date: row.due_date }
        })
    }

    // The other kinds of event as the form has them now.
    eventRateRows() {
        return Array.from(this.element.querySelectorAll("[data-event-rate-row]")).map((row) => ({
            type: row.dataset.eventType,
            own: !!row.querySelector("input[type=radio][value=own]")?.checked,
            direction: row.querySelector("[data-event-rate-direction]")?.value || "incoming",
            amount: parseFloat((row.querySelector("[data-event-rate-amount]")?.value || "").replace(/[$,]/g, "")) || 0,
            unit: row.querySelector("[data-event-rate-unit]")?.value || "per_event",
            settlement: row.querySelector("input[type=radio][name$='[settlement]']:checked")?.value || "direct"
        }))
    }

    // Everything the payments split: each event at its fee, and every date
    // of a kind that's paid ahead.
    planTotal() {
        const amount = parseFloat(this.hasPerEventAmountTarget ? this.perEventAmountTarget.value : 0) || 0
        const discount = this.volumeDiscountOn ? (parseFloat(this.hasPerEventDiscountPercentTarget ? this.perEventDiscountPercentTarget.value : 0) || 0) : 0
        const fee = amount * (discount > 0 && discount <= 100 ? 1 - discount / 100 : 1)
        const pairs = this.bookingTypesValue || []
        if (pairs.length === 0) return fee * (this.eventCount || 0)

        const rates = this.eventRateRows().filter((rate) => rate.own && rate.amount > 0)
        const incoming = this.perEventDirectionValue === "incoming"
        let total = 0
        pairs.forEach(([ , type, hours, own ]) => {
            const terms = own || {}
            const rate = rates.find((r) => r.type === type)
            if (!rate) {
                total += terms.amount ?? fee
            } else if (rate.settlement === "prepaid" && rate.direction === "incoming" && incoming) {
                total += rate.unit === "hourly"
                    ? (terms.total ?? (terms.amount ?? rate.amount) * (hours || 1))
                    : (terms.amount ?? rate.amount)
            }
        })
        return Math.round(total * 100) / 100
    }

    // The payments in date order, each with its amount.
    planPayments() {
        const total = this.planTotal()
        const parts = this.planParts()
            .map((part, index) => ({ ...part, index }))
            .filter((part) => part.due_date && part.percent > 0)
            .sort((a, b) => (a.due_date === b.due_date ? a.index - b.index : (a.due_date < b.due_date ? -1 : 1)))
        let left = total
        return parts.map((part, position) => {
            const last = position === parts.length - 1
            const amount = last ? left : Math.round(total * part.percent) / 100
            left = Math.round((left - amount) * 100) / 100
            return { ...part, amount: Math.round(amount * 100) / 100, number: position + 1, of: parts.length }
        })
    }

    renderPlanRows() {
        if (!this.hasPerEventPlanRowsTarget) return

        const input = "px-3 py-2.5 border border-gray-300 rounded-lg text-sm focus:ring-2 focus:ring-pink-500 focus:border-pink-500"
        const parts = this.planParts()
        this.perEventPlanRowsTarget.innerHTML = this.planRows.map((row, index) => {
            const last = index === this.planRows.length - 1
            const remove = this.planRows.length > 1 ? `
              <button type="button" data-action="click->contract-payments#removePlanRow" data-index="${index}" class="w-11 h-11 sm:w-8 sm:h-8 inline-flex items-center justify-center text-gray-400 hover:text-red-500 hover:bg-red-50 rounded-lg transition-colors cursor-pointer" aria-label="Remove this payment">
                <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" /></svg>
              </button>` : ""
            return `
            <div class="flex flex-wrap items-center gap-2" data-plan-row data-index="${index}">
              <div class="relative w-24">
                <input type="number" step="1" min="0" max="100" value="${parts[index].percent}" ${last ? "readonly tabindex=\"-1\"" : ""}
                       data-plan-percent data-action="input->contract-payments#onPlanInput" aria-label="Percent of the total"
                       class="w-full pl-3 pr-8 ${input} ${last ? "bg-gray-100 text-gray-600" : "bg-white"}">
                <span class="absolute right-3 top-1/2 -translate-y-1/2 text-gray-500 font-medium">%</span>
              </div>
              <span class="text-sm text-gray-500">due</span>
              <input type="date" value="${row.due_date || ""}" data-plan-due data-action="input->contract-payments#onPlanInput" aria-label="Due date"
                     class="bg-white ${input}">
              <span class="text-sm font-semibold text-gray-900" data-plan-amount></span>
              ${last && this.planRows.length > 1 ? `<span class="text-xs text-gray-500">The rest</span>` : ""}
              <div class="ml-auto">${remove}</div>
            </div>`
        }).join("")
        this.updatePlanAmounts()
    }

    // What's typed, into planRows; then the figures that follow from it.
    onPlanInput() {
        this.perEventPlanRowsTarget.querySelectorAll("[data-plan-row]").forEach((el) => {
            const row = this.planRows[parseInt(el.dataset.index)]
            if (!row) return
            const last = parseInt(el.dataset.index) === this.planRows.length - 1
            if (!last) row.percent = parseFloat(el.querySelector("[data-plan-percent]").value) || 0
            row.due_date = el.querySelector("[data-plan-due]").value
        })
        this.hidePlanError()
        this.updatePlanAmounts()
        this.updateSummary()
    }

    // Each row's amount, the last row's percent, and the total they split.
    updatePlanAmounts() {
        if (!this.hasPerEventPlanRowsTarget) return

        const total = this.planTotal()
        const parts = this.planParts()
        let left = total
        this.perEventPlanRowsTarget.querySelectorAll("[data-plan-row]").forEach((el) => {
            const index = parseInt(el.dataset.index)
            const part = parts[index]
            if (!part) return
            const last = index === parts.length - 1
            if (last) el.querySelector("[data-plan-percent]").value = part.percent
            const amount = last ? left : Math.round(total * part.percent) / 100
            left = Math.round((left - amount) * 100) / 100
            el.querySelector("[data-plan-amount]").textContent = this.money(amount)
        })
        if (this.hasPerEventPlanTotalTarget) this.perEventPlanTotalTarget.textContent = this.money(total)
    }

    // A new payment takes an even share with the others, due the day of the
    // first date until another is picked.
    addPlanRow() {
        const dates = (this.bookingTypesValue || []).map(([ date ]) => date).concat(this.bookingDates).sort()
        const due = dates.length > 0 ? this.formatDateForInput(this.bookingCalendarDate(dates[0])) : this.formatDateForInput(new Date())
        this.planRows.push({ percent: 0, due_date: due })
        const even = Math.floor(100 / this.planRows.length)
        this.planRows.forEach((row) => { row.percent = even })
        this.renderPlanRows()
        this.updateSummary()
    }

    removePlanRow(event) {
        this.planRows.splice(parseInt(event.currentTarget.dataset.index), 1)
        this.renderPlanRows()
        this.updateSummary()
    }

    showPlanError(message) {
        if (!this.hasPerEventPlanErrorTarget) return
        this.perEventPlanErrorTarget.textContent = message
        this.perEventPlanErrorTarget.classList.remove("hidden")
        this.perEventPlanConfigTarget.scrollIntoView({ block: "center", behavior: "smooth" })
    }

    hidePlanError() {
        if (this.hasPerEventPlanErrorTarget) this.perEventPlanErrorTarget.classList.add("hidden")
    }

    togglePaymentTermsDays(event) {
        const terms = event.target.value
        const showDays = terms === "before" || terms === "after"

        if (this.hasPerEventTermsDaysConfigTarget) {
            this.perEventTermsDaysConfigTarget.classList.toggle("hidden", !showDays)
        }

        // Update label based on before/after
        if (this.hasPerEventTermsDaysLabelTarget && showDays) {
            this.perEventTermsDaysLabelTarget.textContent = terms === "before" ? "Days before event" : "Days after event"
        }
    }

    updatePerEventTotal() {
        const amount = parseFloat(this.hasPerEventAmountTarget ? this.perEventAmountTarget.value : 0) || 0
        const count = this.eventCount || 1
        const total = amount * count

        if (this.hasPerEventTotalTarget) {
            this.perEventTotalTarget.textContent = `$${total.toFixed(2)}`
        }
        if (this.hasPerEventCountDisplayTarget) {
            this.perEventCountDisplayTarget.textContent = count
        }
        if (this.hasPerEventAmountDisplayTarget) {
            this.perEventAmountDisplayTarget.textContent = amount.toFixed(2)
        }
    }

    syncRevenueShare(event) {
        const target = event.target
        const value = parseInt(target.value) || 0

        if (target === this.revenueOurShareTarget && this.hasRevenueTheirShareTarget) {
            this.revenueTheirShareTarget.value = Math.max(0, 100 - value)
        } else if (target === this.revenueTheirShareTarget && this.hasRevenueOurShareTarget) {
            this.revenueOurShareTarget.value = Math.max(0, 100 - value)
        }

        this.updateSummaryFromConfig()
    }

    // Live update summary based on current structure configuration
    updateSummaryFromConfig() {
        let incoming = 0
        let outgoing = 0
        let details = []

        switch (this.currentStructure) {
            case "flat_fee":
                const flatAmount = parseFloat(this.hasFlatFeeAmountTarget ? this.flatFeeAmountTarget.value : 0) || 0
                const flatDirection = this.hasFlatFeeDirectionTarget ? this.flatFeeDirectionTarget.value : "incoming"

                if (flatDirection === "ticket_revenue_minus_fee") {
                    // We keep our fee across the run, they get whatever's left.
                    const showCount = this.bookingDates.length || this.eventCount || 0
                    const perShowBasis = this.flatFeeBasisValue === "per_show"
                    const totalFee = perShowBasis ? flatAmount * showCount : flatAmount

                    if (totalFee > 0) {
                        incoming = totalFee
                        details.push({
                            label: perShowBasis && showCount > 0
                                ? `Our fee — ${showCount} × $${flatAmount.toFixed(2)}`
                                : "Our fee (from ticket revenue)",
                            amount: totalFee
                        })
                        details.push({ label: "They receive", amount: "TBD (ticket revenue − fee)" })
                    }
                    break
                }

                // Check for deposit
                const hasDeposit = this.depositOn
                let depositAmount = 0
                let remainingAmount = flatAmount

                if (hasDeposit && flatAmount > 0) {
                    const depositFixed = parseFloat(this.hasFlatFeeDepositAmountTarget ? this.flatFeeDepositAmountTarget.value : 0) || 0
                    const depositPercent = parseFloat(this.hasFlatFeeDepositPercentTarget ? this.flatFeeDepositPercentTarget.value : 0) || 0

                    if (depositFixed > 0) {
                        depositAmount = depositFixed
                    } else if (depositPercent > 0) {
                        depositAmount = flatAmount * (depositPercent / 100)
                    }

                    remainingAmount = flatAmount - depositAmount

                    if (depositAmount > 0) {
                        details.push({ label: "Deposit", amount: depositAmount })
                        details.push({ label: "Remaining balance", amount: remainingAmount })
                    }
                }

                if (flatDirection === "incoming") {
                    incoming = flatAmount
                } else {
                    outgoing = flatAmount
                }
                break

            case "per_event":
                const perEventAmount = parseFloat(this.hasPerEventAmountTarget ? this.perEventAmountTarget.value : 0) || 0
                const perEventCount = this.eventCount || 1
                const perEventDirection = this.hasPerEventDirectionTarget ? this.perEventDirectionTarget.value : "incoming"
                let perEventTotal = perEventAmount * perEventCount

                // Update the display values
                this.updatePerEventTotal()

                // Check for volume discount
                const hasDiscount = this.volumeDiscountOn
                let discountAmount = 0

                if (hasDiscount && perEventTotal > 0) {
                    const discountPercent = parseFloat(this.hasPerEventDiscountPercentTarget ? this.perEventDiscountPercentTarget.value : 0) || 0
                    if (discountPercent > 0) {
                        discountAmount = perEventTotal * (discountPercent / 100)
                        details.push({ label: `${perEventCount} events × $${perEventAmount.toFixed(2)}`, amount: perEventTotal })
                        details.push({ label: `Volume discount (${discountPercent}%)`, amount: -discountAmount })
                        perEventTotal = perEventTotal - discountAmount
                    }
                }

                // Paid in a few payments: what they split, rehearsals paid ahead included.
                if (this.planOn) perEventTotal = this.planTotal()

                if (perEventDirection === "incoming") {
                    incoming = perEventTotal
                } else {
                    outgoing = perEventTotal
                }
                break

            case "revenue_share":
                // Revenue share is estimated based on potential revenue - show as TBD
                break

            case "custom":
                // For custom, use the payments array
                incoming = this.payments
                    .filter(p => p.direction === "incoming")
                    .reduce((sum, p) => sum + p.amount, 0)
                outgoing = this.payments
                    .filter(p => p.direction === "outgoing")
                    .reduce((sum, p) => sum + p.amount, 0)
                break
        }

        const net = incoming - outgoing

        // Render detail lines
        if (this.hasSummaryDetailsTarget) {
            if (details.length > 0) {
                this.summaryDetailsTarget.innerHTML = details.map(d => {
                    if (typeof d.amount === "string") {
                        return `<div class="flex justify-between">
                            <span>${d.label}</span>
                            <span class="text-gray-500 italic">${d.amount}</span>
                        </div>`
                    }
                    return `<div class="flex justify-between">
                        <span>${d.label}</span>
                        <span class="${d.amount < 0 ? 'text-green-600' : ''}">${d.amount < 0 ? '-' : ''}$${Math.abs(d.amount).toFixed(2)}</span>
                    </div>`
                }).join("")
                this.summaryDetailsTarget.classList.remove("hidden")
            } else {
                this.summaryDetailsTarget.innerHTML = ""
                this.summaryDetailsTarget.classList.add("hidden")
            }
        }

        if (this.hasTotalIncomingTarget) this.totalIncomingTarget.textContent = `$${incoming.toFixed(2)}`
        if (this.hasTotalOutgoingTarget) this.totalOutgoingTarget.textContent = `$${outgoing.toFixed(2)}`
        if (this.hasNetAmountTarget) {
            this.netAmountTarget.classList.remove("text-green-600", "text-red-600", "text-pink-600")
            if (net > 0) {
                this.netAmountTarget.textContent = `+$${net.toFixed(2)}`
                this.netAmountTarget.classList.add("text-green-600")
            } else if (net < 0) {
                this.netAmountTarget.textContent = `-$${Math.abs(net).toFixed(2)}`
                this.netAmountTarget.classList.add("text-red-600")
            } else {
                this.netAmountTarget.textContent = "$0.00"
                this.netAmountTarget.classList.add("text-pink-600")
            }
        }

        // The list previews what the deal generates, so it follows every change.
        this.renderList()
    }

    // Enter inside the modal accepts it (Tim, 2026-11-18). It sits inside the
    // page's form, so Enter used to submit that form and lose what was typed.
    enterPayment(event) {
        if (event.target.closest("button")) return
        event.preventDefault()
        this.addPayment()
    }

    addPayment() {
        if (!this.hasDescriptionTarget || !this.hasAmountTarget) return

        const description = this.descriptionTarget.value.trim()
        const amount = parseFloat(this.amountTarget.value)
        const direction = this.hasDirectionTarget ? this.directionTarget.value : "incoming"
        const dueDate = this.hasDueDateTarget ? this.dueDateTarget.value : ""

        if (!amount || isNaN(amount) || amount <= 0) {
            this.showPaymentModalError("Enter an amount greater than zero.")
            return
        }

        if (!dueDate) {
            this.showPaymentModalError("Pick a date this payment is due.")
            return
        }

        this.extraPayments.push({
            description: description || "Payment",
            amount: amount,
            direction: direction,
            due_date: dueDate,
            extra: true
        })

        this.clearForm()
        this.closePaymentModal()
        this.updateSummary()
        this.updateHiddenField()
    }

    removePayment(event) {
        const index = parseInt(event.currentTarget.dataset.index)
        this.extraPayments.splice(index, 1)
        this.updateSummary()
        this.updateHiddenField()
    }

    getDateDaysFromNow(days) {
        const date = new Date()
        date.setDate(date.getDate() + days)
        return date.toISOString().split("T")[0]
    }

    formatDateForInput(date) {
        // Format Date object as YYYY-MM-DD for input fields
        const year = date.getFullYear()
        const month = String(date.getMonth() + 1).padStart(2, '0')
        const day = String(date.getDate()).padStart(2, '0')
        return `${year}-${month}-${day}`
    }

    clearForm() {
        if (this.hasDescriptionTarget) this.descriptionTarget.value = ""
        if (this.hasAmountTarget) this.amountTarget.value = ""
        if (this.hasDueDateTarget) this.dueDateTarget.value = ""
        if (this.hasDirectionTarget) {
            this.directionTarget.value = "incoming"
            this.syncChoiceCards()
        }
    }

    renderList() {
        if (!this.hasListTarget) return

        const generated = this.buildGeneratedPayments()
        const extras = this.extraPayments

        if (generated.length === 0 && extras.length === 0) {
            this.listTarget.innerHTML = `
        <div class="text-center py-8 bg-gray-50 rounded-xl border-2 border-dashed border-gray-200">
          <p class="text-gray-500 text-sm">No payments yet.</p>
          <p class="text-gray-400 text-xs mt-1">Fill in the deal above, or add a payment by hand.</p>
        </div>
      `
            return
        }

        const rows = generated.map((payment) => this.paymentRow(payment, null))
            .concat(extras.map((payment, index) => this.paymentRow(payment, index)))

        this.listTarget.innerHTML = rows.join("")
    }

    // One row. `removeIndex` is null for payments the deal generates — those
    // change by editing the deal, not by deleting them here.
    paymentRow(payment, removeIndex) {
        const incoming = payment.direction === "incoming"
        // Keep TBD prefixed with a dollar sign so it reads as "an amount we
        // don't know yet", not a status.
        // A night under a per-show minimum is at least the minimum; the whole
        // run's top-up is up to it.
        const perShowFloor = payment.amount_tbd && payment.source === "Revenue share" && !incoming &&
            this.currentStructure === "revenue_share" && this.guaranteeOn && this.guaranteeScope === "per_show" && this.guaranteeAmount > 0
        let amountText = payment.amount_tbd ? "$TBD" : (incoming ? "+" : "-") + "$" + Number(payment.amount || 0).toFixed(2)
        if (payment.guarantee_up_to) amountText = "Up to " + this.money(payment.guarantee_up_to)
        else if (perShowFloor) amountText = "At least " + this.money(this.guaranteeAmount)
        const directionLabel = incoming ? "They pay us" : "We pay them"

        const removeButton = removeIndex === null ? "" : `
        <button type="button" data-action="click->contract-payments#removePayment" data-index="${removeIndex}" class="w-11 h-11 sm:w-8 sm:h-8 -mr-2 sm:mr-0 inline-flex items-center justify-center text-gray-400 hover:text-red-500 hover:bg-red-50 rounded-lg transition-colors cursor-pointer" aria-label="Remove payment">
          <svg class="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12" />
          </svg>
        </button>`

        return `
      <div class="flex items-center justify-between gap-3 p-3 sm:p-4 bg-white rounded-xl border border-gray-200 shadow-sm" data-payment-line>
        <div class="flex-1 min-w-0">
          <div class="text-[11px] uppercase tracking-wide font-semibold ${incoming ? "text-green-700" : "text-red-700"}">${directionLabel}</div>
          <div class="font-medium text-gray-900 mt-0.5 truncate">${payment.description}</div>
          <div class="text-sm text-gray-500">Due ${this.formatDate(payment.due_date)}</div>
        </div>
        <div class="flex items-center gap-3 flex-shrink-0">
          <span class="font-semibold text-lg ${payment.amount_tbd ? "text-gray-400" : incoming ? "text-green-600" : "text-red-600"}">${amountText}</span>
          ${removeButton}
        </div>
      </div>
    `
    }

    updateSummary() {
        this.updateSummaryFromConfig()
    }

    formatDate(dateStr) {
        const date = new Date(dateStr + "T00:00:00")
        return date.toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" })
    }

    // A per-event payment is named for the event it pays for, e.g. "Jul 1 event",
    // so the payment reads as the thing it's for rather than "Event 1".
    eventDateLabel(bookingDate) {
        const date = new Date(bookingDate)
        return date.toLocaleDateString("en-US", { month: "short", day: "numeric" })
    }

    updateHiddenField() {
        if (this.hasPaymentsJsonTarget) {
            this.paymentsJsonTarget.value = JSON.stringify(this.payments)
        }
    }

    updateStructureJson() {
        if (this.hasStructureJsonTarget) {
            this.structureJsonTarget.value = this.currentStructure
        }
    }

    // Called before form submission to generate payment line items from the current config
    // What the deal above produces, recomputed on demand so the list can show a
    // live preview and the submit path can use exactly the same thing.
    buildGeneratedPayments() {
        const payments = []

        switch (this.currentStructure) {
            case "flat_fee":
                const flatAmount = parseFloat(this.hasFlatFeeAmountTarget ? this.flatFeeAmountTarget.value : 0) || 0
                const flatDirection = this.hasFlatFeeDirectionTarget ? this.flatFeeDirectionTarget.value : "incoming"
                const flatFinalDue = this.hasFlatFeeFinalDueTarget ? this.flatFeeFinalDueTarget.value : ""
                const hasDeposit = this.depositOn

                if (flatDirection === "ticket_revenue_minus_fee") {
                    payments.push(...this.buildMinusFeePayments(flatAmount, flatFinalDue))
                    break
                }

                if (flatAmount > 0) {
                    if (hasDeposit) {
                        const depositFixed = parseFloat(this.hasFlatFeeDepositAmountTarget ? this.flatFeeDepositAmountTarget.value : 0) || 0
                        const depositPercent = parseFloat(this.hasFlatFeeDepositPercentTarget ? this.flatFeeDepositPercentTarget.value : 0) || 0
                        const depositDue = this.hasFlatFeeDepositDueTarget ? this.flatFeeDepositDueTarget.value : ""

                        let depositAmount = depositFixed > 0 ? depositFixed : (flatAmount * depositPercent / 100)
                        let remainingAmount = flatAmount - depositAmount

                        if (depositAmount > 0) {
                            payments.push({
                                description: "Deposit",
                                source: "Flat fee",
                                amount: depositAmount,
                                direction: flatDirection,
                                due_date: depositDue || this.getDateDaysFromNow(7)
                            })
                        }
                        if (remainingAmount > 0) {
                            payments.push({
                                description: "Final Payment",
                                source: "Flat fee",
                                amount: remainingAmount,
                                direction: flatDirection,
                                due_date: flatFinalDue || this.getDateDaysFromNow(30)
                            })
                        }
                    } else {
                        payments.push({
                            description: "Contract payment",
                            source: "Flat fee",
                            amount: flatAmount,
                            direction: flatDirection,
                            due_date: flatFinalDue || this.getDateDaysFromNow(30)
                        })
                    }
                }
                break

            case "per_event":
                const perEventAmount2 = parseFloat(this.hasPerEventAmountTarget ? this.perEventAmountTarget.value : 0) || 0
                const perEventCount2 = this.eventCount || 1
                const perEventDirection2 = this.hasPerEventDirectionTarget ? this.perEventDirectionTarget.value : "incoming"
                const perEventTiming = this.hasPerEventTimingTarget ? this.perEventTimingTarget.value : "per_event"
                const perEventTerms = this.hasPerEventTermsTarget ? this.perEventTermsTarget.value : "due"
                const perEventTermsDaysRaw = this.hasPerEventTermsDaysTarget ? this.perEventTermsDaysTarget.value : "7"
                const perEventTermsDays = perEventTermsDaysRaw !== "" ? parseInt(perEventTermsDaysRaw) : 7

                // Apply discount if enabled
                const hasDiscount2 = this.volumeDiscountOn
                let discountMultiplier = 1
                if (hasDiscount2) {
                    const discountPercent2 = parseFloat(this.hasPerEventDiscountPercentTarget ? this.perEventDiscountPercentTarget.value : 0) || 0
                    if (discountPercent2 > 0) {
                        discountMultiplier = 1 - (discountPercent2 / 100)
                    }
                }

                const perEventFinalAmount = perEventAmount2 * discountMultiplier

                if (perEventTiming === "installments") {
                    // A few payments on chosen dates, each its share of the total.
                    this.planPayments().forEach((part) => {
                        if (part.amount <= 0) return
                        payments.push({
                            description: part.of === 1 ? "Payment" : `Payment ${part.number} of ${part.of}`,
                            source: "Per event",
                            amount: part.amount,
                            direction: perEventDirection2,
                            due_date: part.due_date,
                            plan_part: part.number
                        })
                    })
                } else if (perEventFinalAmount > 0) {
                    if (perEventTiming === "upfront") {
                        // Pay all upfront as single payment
                        const upfrontDue = this.hasPerEventUpfrontDueTarget ? this.perEventUpfrontDueTarget.value : ""
                        payments.push({
                            description: `${perEventCount2} events @ $${perEventFinalAmount.toFixed(2)} each, paid upfront`,
                            source: "Per event",
                            amount: perEventFinalAmount * perEventCount2,
                            direction: perEventDirection2,
                            due_date: upfrontDue || this.getDateDaysFromNow(7)
                        })
                    } else {
                        // Pay for each event individually - create separate payments
                        this.bookingDates.forEach((bookingDate, index) => {
                            let dueDate
                            const eventDate = new Date(bookingDate)

                            if (perEventTerms === "before") {
                                // Due X days before event
                                dueDate = new Date(eventDate)
                                dueDate.setDate(dueDate.getDate() - perEventTermsDays)
                            } else if (perEventTerms === "after") {
                                // Due X days after event
                                dueDate = new Date(eventDate)
                                dueDate.setDate(dueDate.getDate() + perEventTermsDays)
                            } else {
                                // Due on event date
                                dueDate = eventDate
                            }

                            payments.push({
                                description: `${this.eventDateLabel(bookingDate)} event`,
                                source: "Per event",
                                amount: perEventFinalAmount,
                                direction: perEventDirection2,
                                due_date: this.formatDateForInput(dueDate),
                                event_date: bookingDate
                            })
                        })
                    }
                }
                break

            case "revenue_share":
                const ourShare = parseInt(this.hasRevenueOurShareTarget ? this.revenueOurShareTarget.value : 0) || 0
                const hasGuarantee = this.guaranteeOn
                const guaranteeAmount = parseFloat(this.hasRevenueGuaranteeAmountTarget ? this.revenueGuaranteeAmountTarget.value : 0) || 0
                const settlement = this.hasRevenueSettlementTarget ? this.revenueSettlementTarget.value : "same_day"
                // Direction + which share settles depends on who holds the ticket money.
                const settle = this.revenueShareSettlement(ourShare)

                if (ourShare > 0) {
                    // Generate payments based on settlement terms
                    if (settlement === "monthly" && this.bookingDates.length > 0) {
                        // Group bookings by month and create a payment for each month
                        const monthsWithEvents = new Map()
                        this.bookingDates.forEach(bookingDate => {
                            const date = new Date(bookingDate)
                            const monthKey = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`
                            if (!monthsWithEvents.has(monthKey)) {
                                monthsWithEvents.set(monthKey, date)
                            }
                        })

                        // Create a payment for each month, due at the end of that month
                        Array.from(monthsWithEvents.entries()).forEach(([monthKey, firstEventDate]) => {
                            const [year, month] = monthKey.split('-').map(Number)
                            // Last day of the month (day 0 of next month = last day of current month)
                            const dueDate = new Date(year, month, 0)
                            const monthName = firstEventDate.toLocaleDateString('en-US', { month: 'long', year: 'numeric' })

                            payments.push({
                                description: `${monthName} — ${settle.share}% to ${settle.recipient}`,
                                source: "Revenue share",
                                amount: 0,
                                amount_tbd: true,
                                direction: settle.direction,
                                due_date: this.formatDateForInput(dueDate)
                            })
                        })
                    } else if (settlement === "weekly" && this.bookingDates.length > 0) {
                        // Create weekly settlements based on booking dates
                        const weeksWithEvents = new Map()
                        this.bookingDates.forEach(bookingDate => {
                            const date = new Date(bookingDate)
                            // Get the Monday of that week
                            const day = date.getDay()
                            const diff = date.getDate() - day + (day === 0 ? -6 : 1)
                            const weekStart = new Date(date.setDate(diff))
                            const weekKey = weekStart.toISOString().split('T')[0]
                            if (!weeksWithEvents.has(weekKey)) {
                                weeksWithEvents.set(weekKey, new Date(bookingDate))
                            }
                        })

                        Array.from(weeksWithEvents.entries()).forEach(([weekKey, firstEventDate], index) => {
                            const weekDate = new Date(weekKey)
                            // Due the following Monday
                            const dueDate = new Date(weekDate)
                            dueDate.setDate(dueDate.getDate() + 7)

                            payments.push({
                                description: `Week ${index + 1} — ${settle.share}% to ${settle.recipient}`,
                                source: "Revenue share",
                                amount: 0,
                                amount_tbd: true,
                                direction: settle.direction,
                                due_date: this.formatDateForInput(dueDate)
                            })
                        })
                    } else {
                        // Same day or next day - create one payment per event
                        this.bookingDates.forEach((bookingDate, index) => {
                            const eventDate = new Date(bookingDate)
                            let dueDate = new Date(eventDate)

                            if (settlement === "next_day") {
                                dueDate.setDate(dueDate.getDate() + 1)
                            }

                            payments.push({
                                description: `${this.eventDateLabel(bookingDate)} — ${settle.share}% to ${settle.recipient}`,
                                source: "Revenue share",
                                amount: 0,
                                amount_tbd: true,
                                direction: settle.direction,
                                due_date: this.formatDateForInput(dueDate)
                            })
                        })
                    }
                }
                // A per-show minimum floors each night's settlement, so it adds no
                // payment of its own. A whole-run minimum is one payment after the
                // last date, worked out once every date's sales are in: whatever
                // their shares fell short of it (ContractRevenueGuarantee).
                if (hasGuarantee && guaranteeAmount > 0 && this.guaranteeScope === "run" && this.bookingDates.length > 0) {
                    const last = this.bookingCalendarDate(this.bookingDates[this.bookingDates.length - 1])
                    last.setDate(last.getDate() + 1)
                    payments.push({
                        description: "Minimum guarantee for the run",
                        source: "Minimum guarantee",
                        amount: 0,
                        amount_tbd: true,
                        guarantee_up_to: guaranteeAmount,
                        direction: "outgoing",
                        due_date: this.formatDateForInput(last)
                    })
                }
                break

            case "custom":
                // Nothing is generated — a custom schedule is entirely by hand.
                break
        }

        return payments
    }

    // The calendar date a booking falls on. The stored value is a zoned ISO
    // string, so the part before the "T" is already the local date — parsing
    // the whole thing would shift a late show into the next day.
    bookingCalendarDate(bookingDate) {
        const [ year, month, day ] = bookingDate.split("T")[0].split("-").map(Number)
        return new Date(year, month - 1, day)
    }

    // Group the booked dates into the periods we settle on. Weeks start Monday
    // to match Rails, and each period is due on its last show so the settlement
    // always lands inside the period it's paying for.
    bookingPeriods(cadence) {
        const periods = new Map()

        this.bookingDates.forEach((bookingDate) => {
            const date = this.bookingCalendarDate(bookingDate)
            let key
            let label

            if (cadence === "weekly") {
                const day = date.getDay()
                const monday = new Date(date)
                monday.setDate(date.getDate() - (day === 0 ? 6 : day - 1))
                key = this.formatDateForInput(monday)
                label = `week of ${monday.toLocaleDateString("en-US", { month: "short", day: "numeric" })}`
            } else if (cadence === "monthly") {
                key = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}`
                label = date.toLocaleDateString("en-US", { month: "long", year: "numeric" })
            } else {
                key = this.formatDateForInput(date)
                label = date.toLocaleDateString("en-US", { month: "short", day: "numeric" })
            }

            if (!periods.has(key)) periods.set(key, { label, dates: [], lastDate: date })
            const period = periods.get(key)
            period.dates.push(bookingDate)
            if (date > period.lastDate) period.lastDate = date
        })

        return Array.from(periods.values()).sort((a, b) => a.lastDate - b.lastDate)
    }

    // We sell, keep our fee, hand back the rest. Every settlement deducts the
    // fee for the shows it covers, so a week of three shows deducts three
    // shows' worth and the run still deducts the agreed total.
    //
    // Amounts stay TBD until the box office numbers are confirmed — the sync
    // service fills them in as each show's financials land. Descriptions all
    // start with "Ticket revenue" so it can find them again.
    buildMinusFeePayments(flatAmount, flatFinalDue) {
        const cadence = this.flatFeeSettlementValue
        const perShow = this.flatFeePerShow(flatAmount)

        if (cadence === "once" || this.bookingDates.length === 0) {
            // Settling once still deducts the fee for EVERY show: a $200
            // per-show fee across three dates is a $600 deduction, not $200.
            // A whole-run total is already the whole run's fee.
            const count = this.bookingDates.length || this.eventCount || 0
            const perShowPricing = this.flatFeeBasisValue === "per_show" && count > 0
            const totalFee = perShowPricing ? perShow * count : flatAmount
            const feeNote = perShowPricing
                ? `${count} ${count === 1 ? "show" : "shows"} × $${perShow.toFixed(2)} deducted from ticket revenue.`
                : `They receive all ticket revenue minus our $${totalFee.toFixed(2)} deduction.`

            return [ {
                description: `Ticket revenue less $${totalFee.toFixed(2)} fee`,
                source: "Ticket revenue minus fee",
                amount: 0,
                amount_tbd: true,
                direction: "outgoing",
                due_date: flatFinalDue || this.getDateDaysFromNow(30),
                notes: feeNote
            } ]
        }

        return this.bookingPeriods(cadence).map((period) => {
            const fee = perShow * period.dates.length
            const shows = `${period.dates.length} ${period.dates.length === 1 ? "show" : "shows"}`

            return {
                description: `Ticket revenue less $${fee.toFixed(2)} fee — ${period.label}`,
                source: "Ticket revenue minus fee",
                amount: 0,
                amount_tbd: true,
                direction: "outgoing",
                due_date: this.formatDateForInput(period.lastDate),
                notes: `${shows} × $${perShow.toFixed(2)} deducted from this period's ticket revenue.`
            }
        })
    }

    preparePaymentsForSubmit(event) {
        // Paid in a few payments: each needs its date.
        if (this.planOn && (this.planRows.length === 0 || this.planRows.some((row) => !row.due_date))) {
            event?.preventDefault()
            this.showPlanError("Pick the date each payment is due.")
            return
        }
        // The deal's payments, then anything added by hand.
        this.payments = this.buildGeneratedPayments().concat(this.extraPayments)
        this.updateHiddenField()
        this.updateConfigJson()
    }

    updateConfigJson() {
        if (this.hasConfigJsonTarget) {
            this.configJsonTarget.value = JSON.stringify(this.collectConfig())
        }
    }
}
