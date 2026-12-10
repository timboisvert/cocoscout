# frozen_string_literal: true

# One series of a season ("Opening Friday", "Saturday night"): a date from
# each of the season's productions. A series subscriber keeps the same seats
# at every one of its dates, so they all sell on one seat chart.
class TicketPassSeries < ApplicationRecord
  self.table_name = "ticket_pass_series"

  belongs_to :ticket_pass, inverse_of: :series
  has_many :pass_shows, class_name: "TicketPassShow", foreign_key: :ticket_pass_series_id, dependent: :destroy, inverse_of: :series
  has_many :subscriptions, class_name: "TicketSubscription", foreign_key: :ticket_pass_series_id, dependent: :restrict_with_error, inverse_of: :series

  validates :name, presence: true, length: { maximum: 40 }

  # Its dates in date order, with what is needed to sell them.
  def rows
    pass_shows.includes(:ticket_tier, ticket_listing: [ :organization, { show: :location } ]).to_a
              .sort_by { |row| [ row.ticket_listing.starts_at || Time.zone.at(0), row.position ] }
  end

  def chart(for_rows = rows) = for_rows.first&.ticket_listing&.effective_seat_chart
end
