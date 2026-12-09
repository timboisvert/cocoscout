import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = ["modal", "backdrop", "name", "email", "headshot", "initials",
        "status", "amount", "date", "cancelForm", "refundForm", "resendForm",
        "confirmPanel", "actionPanel", "responseLink"]

    open(event) {
        event.preventDefault()
        event.stopPropagation()

        const el = event.currentTarget
        const name = el.dataset.registrantName
        const email = el.dataset.registrantEmail
        const headshotUrl = el.dataset.registrantHeadshot
        const initials = el.dataset.registrantInitials
        const status = el.dataset.registrantStatus
        const amount = el.dataset.registrantAmount
        const date = el.dataset.registrantDate
        const cancelUrl = el.dataset.registrantCancelUrl
        const refundUrl = el.dataset.registrantRefundUrl
        const resendUrl = el.dataset.registrantResendUrl
        const canRefund = el.dataset.registrantCanRefund === "true"
        // What a refund gives back, and the fees they paid on top (if any).
        this.paid = el.dataset.registrantPaid || ""
        this.withoutFees = el.dataset.registrantWithoutFees || ""
        this.buyerFee = el.dataset.registrantBuyerFee || ""
        const responseUrl = el.dataset.registrantResponseUrl

        // Populate modal
        this.nameTarget.textContent = name
        this.emailTarget.textContent = email || "No email"

        if (headshotUrl) {
            this.headshotTarget.innerHTML = `<img src="${headshotUrl}" alt="${name}" class="w-16 h-16 rounded-lg object-cover">`
        } else {
            this.headshotTarget.innerHTML = `<div class="w-16 h-16 rounded-lg bg-gray-200 flex items-center justify-center text-gray-600 font-bold text-lg">${initials}</div>`
        }

        // Status badge
        const statusBadges = {
            confirmed: '<span class="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-green-100 text-green-700">Paid</span>',
            pending: '<span class="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-amber-100 text-amber-700">Pending</span>',
            refunded: '<span class="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-red-100 text-red-700">Refunded</span>',
            cancelled: '<span class="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-gray-100 text-gray-500">Cancelled</span>'
        }
        this.statusTarget.innerHTML = statusBadges[status] || status

        this.amountTarget.textContent = amount
        this.dateTarget.textContent = date

        // Set up form URLs
        this.cancelFormTarget.action = cancelUrl
        if (this.hasRefundFormTarget) {
            this.refundFormTarget.action = refundUrl
        }
        if (this.hasResendFormTarget) {
            this.resendFormTarget.action = resendUrl
        }
        const resendSection = this.element.querySelector('[data-resend-section]')
        if (resendSection) {
            resendSection.classList.toggle('hidden', status !== 'confirmed' || !resendUrl)
        }

        // Show/hide refund option based on status
        const refundSection = this.element.querySelector('[data-refund-section]')
        if (refundSection) {
            refundSection.classList.toggle('hidden', !canRefund)
        }
        const cancelSection = this.element.querySelector('[data-cancel-section]')
        if (cancelSection) {
            cancelSection.classList.toggle('hidden', status === 'refunded' || status === 'cancelled')
        }

        // Show/hide questionnaire response link
        if (this.hasResponseLinkTarget) {
            if (responseUrl) {
                this.responseLinkTarget.classList.remove('hidden')
                this.responseLinkTarget.href = responseUrl
            } else {
                this.responseLinkTarget.classList.add('hidden')
            }
        }

        // Reset to action panel
        this.showActionPanel()

        // Show modal
        this.modalTarget.classList.remove('hidden')
        this.backdropTarget.classList.remove('hidden')
    }

    close(event) {
        if (event) {
            event.preventDefault()
            event.stopPropagation()
        }
        this.modalTarget.classList.add('hidden')
        this.backdropTarget.classList.add('hidden')
    }

    showConfirmCancel(event) {
        event.preventDefault()
        this.actionPanelTarget.classList.add('hidden')
        this.confirmPanelTarget.classList.remove('hidden')
        this.confirmPanelTarget.dataset.action = 'cancel'
        this.confirmPanelTarget.querySelector('[data-confirm-title]').textContent = 'Remove Registrant'
        this.confirmPanelTarget.querySelector('[data-confirm-message]').textContent = 'This will remove them from the course without issuing a refund.'
        this.keepFees(false)
        this.cancelFormTarget.classList.remove('hidden')
        if (this.hasRefundFormTarget) this.refundFormTarget.classList.add('hidden')
    }

    showConfirmRefund(event) {
        event.preventDefault()
        this.actionPanelTarget.classList.add('hidden')
        this.confirmPanelTarget.classList.remove('hidden')
        this.confirmPanelTarget.dataset.action = 'refund'
        this.confirmPanelTarget.querySelector('[data-confirm-title]').textContent = 'Refund and remove'
        this.confirmPanelTarget.querySelector('[data-confirm-message]').textContent =
            `This refunds ${this.paid || 'what they paid'} to their card and removes them from the course. Card processing is not returned on a refund, so it comes out of your organization's money.`
        this.keepFees(Boolean(this.buyerFee))
        if (this.hasRefundFormTarget) this.refundFormTarget.classList.remove('hidden')
        this.cancelFormTarget.classList.add('hidden')
    }

    // The "Keep the fees" choice, offered only on a refund of a registration
    // whose student paid fees on top.
    keepFees(show) {
        const box = this.element.querySelector('[data-keep-fees]')
        if (!box) return

        box.classList.toggle('hidden', !show)
        const checkbox = box.querySelector('input[type="checkbox"]')
        if (checkbox) checkbox.checked = false
        const label = box.querySelector('[data-keep-fees-label]')
        if (label && show) label.textContent = `Keep the fees: refund ${this.withoutFees}, not the ${this.buyerFee} of fees they paid on top.`
    }

    showActionPanel() {
        this.keepFees(false)
        if (this.hasActionPanelTarget) this.actionPanelTarget.classList.remove('hidden')
        if (this.hasConfirmPanelTarget) this.confirmPanelTarget.classList.add('hidden')
        this.cancelFormTarget.classList.add('hidden')
        if (this.hasRefundFormTarget) this.refundFormTarget.classList.add('hidden')
    }

    backdropClick(event) {
        if (event.target === this.backdropTarget) {
            this.close(event)
        }
    }
}
