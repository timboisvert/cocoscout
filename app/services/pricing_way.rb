# frozen_string_literal: true

# Switching how a production or a date is priced (Pay what you can, Tim
# 2026-12-19): Fixed price (its ticket types) or Pay what you can (one
# ticket, each buyer choosing what they pay). The other way's types are
# put away, never deleted, and come back on switching back.
#
# A production's dates that follow it switch with it, except those that
# have sold a ticket: they keep their way, taking the production's types
# as their own (TicketListing#take_own_prices!). A date with its own
# prices that has sold can't change its way.
class PricingWay
  class Error < StandardError; end

  WAYS = %w[fixed pay_what_you_can].freeze

  # The dates of a production that would keep their way: they follow the
  # production and have sold a ticket.
  def self.keeping(setup)
    setup.listings.where(inherits_tiers: true).where.not(status: "canceled")
         .where(id: Ticket.where(status: Ticket::SOLD_STATUSES).select(:ticket_listing_id))
         .includes(:show).sort_by { |listing| listing.show.date_and_time }
  end

  # agreed: a signed contract's nights are priced as it says, whatever the
  # box office allows for new choices now.
  def self.switch!(owner, to:, agreed: false)
    raise Error, "Choose Fixed price or Pay what you can." unless WAYS.include?(to)

    organization = owner.organization
    raise Error, "Your box office doesn't allow Pay what you can. Switch it on in Ticketing settings, Fees and taxes." if to == "pay_what_you_can" && !agreed && !TicketingProfile.for(organization).pwyc_enabled?

    kept = []
    # Locked, so two people switching at once can't each make a ticket.
    owner.with_lock do
      if owner.is_a?(ProductionTicketing)
        kept = keeping(owner)
        kept.each(&:take_own_prices!)
      elsif owner.tickets.where(status: Ticket::SOLD_STATUSES).exists?
        raise Error, "This date has sold tickets, so it keeps the way it's priced."
      end
      put_away!(owner, to)
      ProductionTicketingSync.sync_all!(owner) if owner.is_a?(ProductionTicketing)
    end
    kept
  end

  # The Pay what you can box saved (manage/pricing/pwyc_box): the minimum,
  # the amounts (own or not), how many tickets, where it sells, and the
  # description. Raises Error with the box's words.
  def self.save_box!(owner, tier, raw)
    minimum = 0
    if raw[:minimum_on] == "1"
      minimum = PricingOptions.cents_from(raw[:minimum])
      raise Error, "Enter a minimum amount of at least $1.00, or turn off the minimum." if minimum.nil? || minimum < TicketTier::PWYC_LEAST_PAID_CENTS
    end
    quantity = raw[:quantity].to_s.strip.presence&.to_i
    raise Error, "Enter how many tickets to sell, or leave it empty for as many as the room holds." if quantity && quantity < 1

    TicketTier.transaction do
      owner.update!(PricingOptions.own_attributes(raw))
      tier.update!(price_cents: minimum, quantity: quantity, sells_at: raw[:sells_at].presence_in(TicketTier::SELLS_AT) || tier.sells_at,
                   description: raw[:description].to_s.squish.presence)
      ProductionTicketingSync.sync_all!(owner) if owner.is_a?(ProductionTicketing)
    end
  rescue ActiveRecord::RecordInvalid => e
    raise Error, e.record.errors.full_messages.to_sentence
  end

  # The way's own types out, the other way's put away. Pay what you can
  # starts as one ticket with no minimum and no limit beyond the room.
  def self.put_away!(owner, to)
    tiers = owner.ticket_tiers.where(archived_at: nil)
    tiers.where.not(pricing: to).update_all(put_away: true, updated_at: Time.current)
    tiers.where(pricing: to).update_all(put_away: false, updated_at: Time.current)
    return unless to == "pay_what_you_can" && !tiers.where(pricing: to).exists?

    ticket = owner.ticket_tiers.create!(name: TicketTier::PWYC_NAME, pricing: "pay_what_you_can", price_cents: 0,
                                        position: 0, sells_at: "everywhere")
    # By the seat, the one ticket sells every section the fixed types
    # sold, so the room isn't sold out until someone paints it.
    # A table sold whole is never Pay what you can, so its section is left out.
    TicketTierZone.where(ticket_tier_id: tiers.where.not(pricing: to).select(:id))
                  .where.not(seat_section_id: SeatSection.where(table_sale: "table").select(:id))
                  .distinct.pluck(:seat_section_id).each do |section_id|
      ticket.zones.create!(seat_section_id: section_id)
    end
  end
end
