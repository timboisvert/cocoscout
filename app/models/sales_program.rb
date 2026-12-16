# frozen_string_literal: true

# One program of emails for each kind of organization: four emails, on day
# 1, 5, 12, and 26. Their words are ContentTemplates (Sales::Texts).
class SalesProgram < ApplicationRecord
  STEPS = 4
  # Days after email 1.
  DAYS_AFTER = { 1 => 0, 2 => 4, 3 => 11, 4 => 25 }.freeze

  has_many :leads, dependent: :nullify
  has_many :sales_emails, through: :leads

  scope :in_order, -> { order(:position, :id) }

  def self.day_words(step) = "Day #{DAYS_AFTER.fetch(step) + 1}"

  def paused? = paused_at.present?
  def started?(today = Date.current) = starts_on.present? && starts_on <= today
  def running?(today = Date.current) = started?(today) && !paused?
  def text_key(step) = "sales_#{key}_#{step}"
end
