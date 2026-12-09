# frozen_string_literal: true

# Seats held on every date of a production (the redrawn Seating section,
# "Held on every date"): house seats, press seats, a block another site
# sells. Each coming date that sells on the hold's chart gets its own
# TicketSeatHold of these seats (Ticketing::StandingHolds), let go by itself
# some hours before the show, or only by hand. A date's own hold can be let
# go on that date's seat map without touching the others.
class ProductionSeatHold < ApplicationRecord
  KINDS = %w[house outside_sale members manual].freeze
  HOURS = { 1 => "1 hour before the show", 2 => "2 hours before the show", 4 => "4 hours before the show", 24 => "The day before the show", 48 => "2 days before the show" }.freeze

  belongs_to :organization
  belongs_to :production_ticketing
  belongs_to :seat_chart
  belongs_to :created_by, class_name: "User", optional: true

  normalizes :name, with: ->(name) { name.to_s.squish }
  validates :name, presence: true, length: { maximum: 80 }
  validates :kind, inclusion: { in: KINDS }
  validates :release_hours_before, inclusion: { in: HOURS.keys }, allow_nil: true
  validate :has_seats_of_its_chart

  def kind_label = TicketSeatHold::KIND_LABELS.fetch(kind)

  def seats = Seat.where(id: seat_ids).includes(:seat_section).to_a

  # "Let go 2 hours before the show", "Held until you let them go".
  def release_words
    return "Held until you let them go on a date" unless release_hours_before

    "Let go #{HOURS.fetch(release_hours_before).sub(/\AThe /, 'the ')}"
  end

  # "Orchestra, D 8 to D 11 and E 3": runs of seats side by side read as one.
  def seat_words
    seats.group_by(&:seat_section).sort_by { |section, _| section.position }.map do |section, list|
      runs = list.group_by(&:row_label).sort.flat_map do |_, row|
        row.sort_by(&:number).slice_when { |a, b| b.number != a.number + 1 }.map { |run| run.size > 1 ? "#{run.first.label} to #{run.last.label}" : run.first.label }
      end
      "#{section.name}, #{runs.to_sentence}"
    end.join("; ")
  end

  private

  def has_seats_of_its_chart
    errors.add(:base, "Pick the seats to hold.") if seat_ids.blank?
    return if seat_ids.blank? || seat_chart.nil?

    on_chart = Seat.joins(:seat_section).where(seat_sections: { seat_chart_id: seat_chart_id }, id: seat_ids).count
    errors.add(:base, "Those seats aren't on #{seat_chart.name}.") unless on_chart == seat_ids.uniq.size
  end
end
