# frozen_string_literal: true

module Sales
  # 20% or 10%: an organization's year one is the twelve months from its
  # first paid sale through CocoScout. Comps, free tickets, and cash carry no
  # fee, so they don't start it, and a new rep never starts it again. Money
  # earned before any sale is at year one's rate.
  module Rate
    module_function

    def percent(rep, organization, at)
      first = first_sale_at(organization)
      first && at.to_date >= first.to_date.next_year ? rep.later_percent : rep.first_year_percent
    end

    def first_sale_at(organization)
      paid = [
        TicketOrder.where(organization_id: organization.id, money_path: "cocoscout", exchanged_from_id: nil),
        TicketPassHolding.where(organization_id: organization.id), TicketMembership.where(organization_id: organization.id),
        TicketDonation.where(organization_id: organization.id),
        CourseRegistration.joins(course_offering: :production).where(productions: { organization_id: organization.id })
      ].filter_map { |sales| sales.where(platform_fee_cents: 1..).minimum(:paid_at) }
      group = OrgCashEntry.where(organization_id: organization.id, source_type: "TicketGroupBooking", entry_type: "ticket_sale", amount_cents: ...0).minimum(:occurred_at)
      [ *paid, group ].compact.min
    end

    # The day year one ends and 10% begins, once there is a first sale.
    def changes_on(organization) = first_sale_at(organization)&.to_date&.next_year
  end
end
