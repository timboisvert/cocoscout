import { Controller } from "@hotwired/stimulus"
import { confirmDialog } from "controllers/lib/confirm_dialog"

export default class extends Controller {
    // A person joins a group by invitation only. The search of every group
    // and its Join button are gone: anyone signed in could add themselves
    // to any group with them.
    static targets = ["list"]

    async removeGroup(event) {
        event.preventDefault()
        const membershipId = event.currentTarget.dataset.membershipId

        if (!(await confirmDialog({ title: "Leave group?", message: "Are you sure you want to leave this group?", confirmText: "Leave group" }))) {
            return
        }

        try {
            const response = await fetch(`/profile/leave_group/${membershipId}`, {
                method: 'DELETE',
                headers: {
                    'X-CSRF-Token': document.querySelector('[name="csrf-token"]').content
                }
            })

            if (!response.ok) {
                const data = await response.json()
                throw new Error(data.error || 'Failed to leave group')
            }

            // Remove the membership element from the DOM
            const membershipElement = document.querySelector(`[data-membership-id="${membershipId}"]`)
            if (membershipElement) {
                membershipElement.remove()
            }

            // Check if list is empty and show message
            const list = this.listTarget
            if (list.children.length === 0) {
                list.innerHTML = '<p class="text-sm text-gray-500 italic py-4 text-center">You\'re not part of any groups yet</p>'
            }
        } catch (error) {
            console.error('Leave group error:', error)
            alert(error.message || 'Failed to leave group. Please try again.')
        }
    }

    async toggleVisibility(event) {
        const checkbox = event.currentTarget
        const membershipId = checkbox.dataset.membershipId
        const showOnProfile = checkbox.checked

        try {
            const response = await fetch('/profile/toggle_group_visibility', {
                method: 'PATCH',
                headers: {
                    'Content-Type': 'application/json',
                    'X-CSRF-Token': document.querySelector('[name="csrf-token"]').content
                },
                body: JSON.stringify({
                    membership_id: membershipId,
                    show_on_profile: showOnProfile
                })
            })

            if (!response.ok) {
                const data = await response.json()
                throw new Error(data.error || 'Failed to update visibility')
            }
        } catch (error) {
            console.error('Toggle visibility error:', error)
            // Revert checkbox state
            checkbox.checked = !showOnProfile
            alert(error.message || 'Failed to update visibility. Please try again.')
        }
    }
}
