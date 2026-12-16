# frozen_string_literal: true

# Which rep an organization's sales count for, and between which days. An
# organization with none has no rep, and nobody earns anything on it: that
# is every organization from before January 2027. Never shown to an
# organization.
class SalesAssignment < ApplicationRecord
  belongs_to :organization
  belongs_to :sales_rep
  belongs_to :lead, optional: true
  belongs_to :created_by, class_name: "User", optional: true

  validates :starts_on, presence: { message: "Choose the day it starts." }
  validate :ends_after_it_starts

  after_commit -> { Sales::CommissionRebuildJob.perform_later(organization_id) }, on: %i[create update], if: :days_changed?

  def self.now_for(organization) = where(organization: organization, ends_on: nil).includes(:sales_rep).first
  def self.latest_for(organization) = where(organization: organization).includes(:sales_rep).order(:starts_on, :id).last

  # Who it counts for on a day.
  def self.on(organization, date)
    where(organization: organization, starts_on: ..date).where("ends_on IS NULL OR ends_on >= ?", date).order(:starts_on, :id).last
  end

  # The rep from a day on. Whoever had it before keeps what they earned.
  def self.give!(organization, rep, starts_on: Date.current, lead: nil, note: nil, by: nil)
    transaction do
      where(organization: organization, ends_on: nil).find_each { |current| current.hand_over!(starts_on) }
      create!(organization: organization, sales_rep: rep, starts_on: starts_on, lead: lead, note: note.presence, created_by: by)
    end
  end

  # Ended from the day before another rep's first day; one that would have
  # had no days at all never counted.
  def hand_over!(day) = day <= starts_on ? destroy! : end!(day - 1)

  def end!(on, note: nil)
    update!(ends_on: [ on, starts_on ].max, note: note.presence || self.note)
  end

  def ended? = ends_on.present? && ends_on < Date.current

  private

  def days_changed? = previously_new_record? || saved_change_to_starts_on? || saved_change_to_ends_on?

  def ends_after_it_starts
    errors.add(:ends_on, "Choose a last day after the first.") if ends_on && starts_on && ends_on < starts_on
  end
end
