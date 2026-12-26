# frozen_string_literal: true

# A campaign (1.6, Nonprofits): a goal, a page, and a fund. While it runs,
# donations requested at checkout, while working the door, and on the
# organization's donation page go to it, and its own page has a short
# address, cocoscout.com/d/ and five characters (ShortKeyService).
#
# What it raised is its donations' own numbers (TicketDonation), given by
# card or recorded by hand, so its page and the Donations page never
# disagree.
class DonationCampaign < ApplicationRecord
  PROGRESS = {
    "raised_and_goal" => "Dollars raised and the goal",
    "raised" => "Dollars raised",
    "none" => "Nothing about the total"
  }.freeze
  WHERE = { at_checkout: "At checkout, for every show", at_door: "While working the door", on_page: "On your donation page" }.freeze
  NAME_LIMIT = 60
  PURPOSE_LIMIT = 100
  STORY_LIMIT = 600

  belongs_to :organization
  belongs_to :fund, optional: true
  has_many :ticket_donations, dependent: :nullify
  has_one_attached :picture

  normalizes :name, with: ->(n) { n.to_s.squish }
  normalizes :purpose, with: ->(p) { p.to_s.squish.presence }
  normalizes :story, with: ->(s) { s.to_s.strip.presence }

  validates :name, presence: true, length: { maximum: NAME_LIMIT }
  validates :purpose, length: { maximum: PURPOSE_LIMIT }
  validates :story, length: { maximum: STORY_LIMIT }
  validates :goal_cents, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 100_000_000_00 }, allow_nil: true
  validates :progress, inclusion: { in: PROGRESS.keys }
  validate :ends_after_it_starts
  validate :fund_is_ours
  validate :acceptable_picture

  scope :newest, -> { order(created_at: :desc, id: :desc) }
  scope :not_ended, -> { where(ended_at: nil) }

  # The running campaign that donations given in a place go to: at
  # checkout, while working the door, or on the organization's donation
  # page. Only one is requested in a place at a time (request_only_here!).
  def self.requested(organization, where)
    raise ArgumentError, "unknown place #{where}" unless WHERE.key?(where)

    organization.donation_campaigns.not_ended.where(where => true).newest.detect(&:taking_donations?)
  end

  def goal = goal_cents && goal_cents / 100.0

  def goal=(value)
    text = value.to_s.delete(",$ ")
    self.goal_cents = text.present? ? (text.to_d * 100).to_i : nil
  end

  # Its short address's five characters, made the first time they're needed.
  def short_code!
    return short_code if short_code.present?

    code = ShortKeyService.generate(type: :campaign)
    self.class.transaction(requires_new: true) { self.class.where(id: id, short_code: nil).update_all(short_code: code) }
    self.short_code = self.class.where(id: id).pick(:short_code)
    clear_attribute_change(:short_code)
    short_code
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  def today = Time.current.in_time_zone(organization.time_zone.presence || "UTC").to_date
  def ended? = ended_at.present? || (ends_on.present? && ends_on < today)
  def upcoming? = !ended? && starts_on.present? && starts_on > today
  def running? = !ended? && !upcoming?

  def given = ticket_donations.given
  def raised_cents = @raised_cents ||= given.sum(:total_cents)
  def donations_count = @donations_count ||= given.count
  def reached_goal? = goal_cents.present? && raised_cents >= goal_cents
  def percent = goal_cents.to_i.positive? ? (raised_cents * 100 / goal_cents) : nil
  # The bar never runs past its track.
  def bar_percent = [ percent.to_i, 100 ].min

  # Its page takes donations: running, and not closed by reaching its goal.
  def taking_donations? = running? && !(closes_at_goal? && reached_goal?)

  def show_raised? = progress != "none"
  def show_goal? = progress == "raised_and_goal" && goal_cents.present?
  def progress_words = PROGRESS.fetch(progress)
  def past_goal_words = closes_at_goal? ? "Stops taking donations" : "Keeps taking donations"

  # "Running until March 31, 2027"
  def status_words
    day = ->(date) { date.strftime("%B %-d, %Y") }
    if ended_at then "Ended #{day.call(ended_at.in_time_zone(organization.time_zone.presence || 'UTC').to_date)}"
    elsif ended? then "Ended #{day.call(ends_on)}"
    elsif upcoming? then "Starts #{day.call(starts_on)}"
    elsif closes_at_goal? && reached_goal? then "Reached its goal"
    elsif ends_on then "Running until #{day.call(ends_on)}"
    else "Running"
    end
  end

  # Where it's requested, in a sentence's worth of words.
  def where_words = WHERE.filter_map { |key, words| words if self[key] }

  # A place has one campaign at a time: switching this one on there takes
  # the others off. Returns the names of the campaigns it took over from.
  def request_only_here!
    WHERE.keys.select { |key| self[key] }.flat_map do |key|
      others = organization.donation_campaigns.not_ended.where(key => true).where.not(id: id)
      names = others.pluck(:name)
      others.update_all(key => false, updated_at: Time.current)
      names
    end.uniq
  end

  private

  def ends_after_it_starts
    errors.add(:ends_on, "is before it starts") if starts_on && ends_on && ends_on < starts_on
  end

  def fund_is_ours
    errors.add(:fund, "is not one of your funds") if fund && fund.organization_id != organization_id
  end

  def acceptable_picture
    return unless picture.attached?

    errors.add(:picture, "must be a JPG, PNG, or WebP") unless picture.content_type.in?(%w[image/jpeg image/png image/webp])
    errors.add(:picture, "must be under 10 MB") if picture.byte_size > 10.megabytes
  end
end
