# frozen_string_literal: true

# What an issue of The Scouting Report can say about the reader's own
# organization (EmailFillIns::SCOUTING): its name, how many followers it
# has, how many of its dates are on sale, how many tickets it sold in the
# last 30 days, and how many emails to followers it has left. Each is a
# small count read as the copy is written. A number that is zero is left
# blank, so the issue's own fallback word reads instead ("your followers",
# never "0 followers").
module ScoutingReportNumbers
  module_function

  def for(organization, first_name: nil)
    return { "first_name" => first_name.to_s } unless organization

    {
      "first_name" => first_name.to_s,
      "organization_name" => organization.name.to_s,
      "followers" => words(organization.followers.subscribed.count),
      "dates_on_sale" => words(dates_on_sale(organization)),
      "tickets_sold" => words(tickets_sold(organization)),
      "emails_left" => words(FollowerEmailAllowance.new(organization).left)
    }
  end

  # Upcoming dates buyers can get tickets to on CocoScout right now.
  def dates_on_sale(organization)
    TicketListing.where(organization_id: organization.id).on_sale_now.joins(:show)
                 .where(shows: { canceled: false }).where("shows.date_and_time > ?", Time.current).count
  end

  # Tickets on orders paid in the last 30 days that are still good.
  def tickets_sold(organization, since: 30.days.ago)
    Ticket.sold.joins(:ticket_order).where(ticket_orders: { organization_id: organization.id }).where("ticket_orders.paid_at >= ?", since).count
  end

  def words(number)
    number.to_i.positive? ? ActiveSupport::NumberHelper.number_to_delimited(number) : ""
  end
end
