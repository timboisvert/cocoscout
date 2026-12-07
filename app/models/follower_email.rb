# frozen_string_literal: true

# An email to followers ("Emails" on Newsletters): a list of blocks
# (EmailBlocks) the composer builds, sent to lists and segments. Draft until
# sent, or scheduled for a set time; then each follower's copy is a
# FollowerEmailDelivery. One written before blocks was the manager's words
# (an ActionText body) and then its shows; EmailBlocks.for reads it the same
# way.
#
# Three kinds:
#   newsletter       an organization's email to its followers
#   welcome          the one an organization writes once, sent to each new
#                    follower by itself (FollowerWelcome); never "sent"
#   scouting_report  CocoScout's own newsletter to the people who run
#                    organizations (ScoutingReport); it has no organization,
#                    and its copies go to users
class FollowerEmail < ApplicationRecord
  STATUSES = %w[draft scheduled sending sent].freeze
  KINDS = %w[newsletter welcome scouting_report].freeze

  belongs_to :organization, optional: true
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :sent_by, class_name: "User", optional: true
  belongs_to :scheduled_by, class_name: "User", optional: true
  # Waiting for CocoScout to look before it sends (NewsletterGuards).
  belongs_to :held_by, class_name: "User", optional: true
  belongs_to :cleared_by, class_name: "User", optional: true
  # A second send of an earlier email, to the people who didn't open it.
  belongs_to :resend_of, class_name: "FollowerEmail", optional: true
  has_many :follower_email_deliveries, dependent: :destroy
  has_many :follower_email_links, dependent: :destroy
  has_rich_text :body
  # The pictures its image blocks show.
  has_many_attached :images

  validates :status, inclusion: { in: STATUSES }
  validates :kind, inclusion: { in: KINDS }
  validates :organization, presence: true, unless: :scouting_report?

  before_save :note_shows_sold_out_when_added, if: -> { organization_id && will_save_change_to_blocks? && blocks.is_a?(Array) }

  scope :newsletters, -> { where(kind: "newsletter") }
  scope :scouting_reports, -> { where(kind: "scouting_report") }
  scope :drafts, -> { newsletters.where(status: "draft").order(updated_at: :desc) }
  scope :scheduled, -> { newsletters.where(status: "scheduled").order(:scheduled_at) }
  scope :sent_or_sending, -> { newsletters.where(status: %w[sending sent]).order(sent_at: :desc) }
  scope :waiting_for_a_look, -> { where(status: "draft").where.not(held_at: nil).order(:held_at) }

  def draft? = status == "draft"
  def scheduled? = status == "scheduled"
  def sent? = status == "sent"
  def newsletter? = kind == "newsletter"
  def welcome? = kind == "welcome"
  def scouting_report? = kind == "scouting_report"

  def list_ids = Array(targets["list_ids"]).map(&:to_i).uniq
  def segment_ids = Array(targets["segment_ids"]).map(&:to_i).uniq

  # The lists it names. An email still to go can only name the
  # organization's own lists; one that already went keeps the name of a
  # contractor's box it was sent to, from before those became the
  # contractor's own (Tim, 2026-12-07).
  def lists
    scope = MailingList.where(organization_id: organization_id, id: list_ids)
    %w[sending sent].include?(status) ? scope : scope.own
  end

  def segments
    organization.segments.where(id: segment_ids)
  end

  # What it is made of, whenever it was written.
  def content_blocks = EmailBlocks.for(self)
  def written? = EmailBlocks.written?(self)

  # The shows its blocks name, in the order they come; only this
  # organization's.
  def shows
    ids = EmailBlocks.show_ids_in(self)
    return [] if ids.empty? || organization_id.nil?

    found = Show.joins(:production).where(productions: { organization_id: organization_id }, id: ids).includes(:production).index_by(&:id)
    ids.filter_map { |id| found[id] }
  end

  def audience
    FollowerAudience.new(self)
  end

  # The utm campaign its links carry, so a ticket sold from it counts here.
  def campaign_key = "fe-#{id}"

  def ticket_orders
    FollowerEmailSales.orders_for(organization).where("ticket_orders.utm ->> 'campaign' = ?", campaign_key)
  end

  def counts
    @counts ||= follower_email_deliveries.group(:status).count
  end

  private

  # An "A show" block remembers whether its date was already sold out when
  # it was put in, so the check before sending says a date "sold out since
  # you added it" only when that is true (FollowerEmailCheck).
  def note_shows_sold_out_when_added
    before = Array(blocks_was).select { |block| block.is_a?(Hash) }.index_by { |block| [ block["id"], block["show_id"].to_i ] }
    self.blocks = blocks.map do |block|
      next block unless block.is_a?(Hash) && block["type"] == "show" && block["show_id"].present?

      was = before[[ block["id"], block["show_id"].to_i ]]
      sold_out = was ? was["sold_out_when_added"] : sold_out_now?(block["show_id"])
      sold_out ? block.merge("sold_out_when_added" => true) : block.except("sold_out_when_added")
    end
  end

  def sold_out_now?(show_id)
    show = Show.joins(:production).find_by(id: show_id, productions: { organization_id: organization_id })
    show.present? && EmailShowFacts.for(show, organization, cached: true).sold_out?
  end
end
