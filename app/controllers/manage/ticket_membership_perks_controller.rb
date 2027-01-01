# frozen_string_literal: true

module Manage
  # Memberships → Perks (the 1.7 plan's §7): the organization's own perks,
  # one list for every level. A perk is words it writes once and checks off
  # on each level; it's listed on the members page and is the
  # organization's to honor. Adding and changing happen in one window.
  class TicketMembershipPerksController < Manage::TicketingBaseController
    def index
      @perks = Current.organization.ticket_membership_perks.in_order.includes(:levels).to_a
      @members_url = tickets_members_url(org: ticketing_profile.slug)
    end

    def create
      org = Current.organization
      perk = org.ticket_membership_perks.new(name: params.dig(:ticket_membership_perk, :name), position: (org.ticket_membership_perks.maximum(:position) || 0) + 1)
      if perk.save
        redirect_to manage_ticket_membership_perks_path, notice: "#{perk.name} added. Check it off on each level that has it."
      else
        redirect_to manage_ticket_membership_perks_path, alert: perk.errors.full_messages.to_sentence
      end
    end

    # New words show on the members page. A member keeps the words they
    # joined with (TicketMembership#perks).
    def update
      perk = Current.organization.ticket_membership_perks.find(params[:id])
      if perk.update(name: params.dig(:ticket_membership_perk, :name))
        perk.levels.each(&:sync_extras!)
        redirect_to manage_ticket_membership_perks_path, notice: "Saved."
      else
        redirect_to manage_ticket_membership_perks_path, alert: perk.errors.full_messages.to_sentence
      end
    end

    # Move up and Move down: the whole list's order, saved at once.
    def reorder
      perks = Current.organization.ticket_membership_perks.index_by { |perk| perk.id.to_s }
      TicketMembershipPerk.transaction do
        params.fetch(:perks, {}).each_value do |row|
          perk = perks[row[:id].to_s] or next
          perk.update!(position: row[:position].to_i)
        end
      end
      Current.organization.ticket_membership_levels.each(&:sync_extras!)
      redirect_to manage_ticket_membership_perks_path, status: :see_other
    end

    # It comes off every level and the members page. Members who joined
    # with it keep it until their membership ends.
    def destroy
      perk = Current.organization.ticket_membership_perks.find(params[:id])
      levels = perk.levels.to_a
      perk.destroy!
      levels.each(&:sync_extras!)
      redirect_to manage_ticket_membership_perks_path, notice: "#{perk.name} removed.", status: :see_other
    end
  end
end
