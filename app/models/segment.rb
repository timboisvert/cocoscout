# frozen_string_literal: true

# Followers picked by what they did (Newsletters): "Regulars", "Hasn't been
# back", "Burlesque crowd, no ticket yet". A segment is a saved question; it
# keeps itself current, and nobody maintains it. Its rule is a tree of
# conditions and groups (SegmentRules holds the shape and every kind of
# condition), answered by one query (SegmentQuery) and read back as a
# sentence (SegmentSentence).
#
# A starter (`starter_key`) is one every organization begins with
# (SegmentStarters). It is an ordinary segment: it can be changed, renamed,
# duplicated, or removed.
#
# Each day the app notes who joined and who left (SegmentRecord). Changing
# the rule starts that record again.
class Segment < ApplicationRecord
  CONDITION_TYPES = SegmentRules::TYPES.keys.freeze

  belongs_to :organization
  has_many :segment_members, dependent: :delete_all
  has_many :segment_days, dependent: :delete_all

  normalizes :name, with: ->(name) { name.to_s.squish }

  before_validation :tidy_rule
  validates :name, presence: true
  validate :rule_holds_together, if: -> { new_record? || will_save_change_to_rule? }
  before_save :note_rule_change
  after_save :start_record_again, if: -> { saved_change_to_rule_changed_at? && !previously_new_record? }

  scope :starters, -> { where.not(starter_key: nil) }
  scope :yours, -> { where(starter_key: nil) }

  def starter? = starter_key.present?

  # The rule as a tree, whenever it was saved.
  def tree = SegmentRules.clean(rule)

  # Its top-level parts: conditions and groups.
  def conditions = Array(tree["conditions"])

  def match_any? = tree["match"] == "any"

  # The organization's followers this segment picks, subscribed or not; a
  # send narrows it to who can be emailed.
  def followers
    SegmentQuery.new(organization, rule, inside: id).followers
  end

  # One sentence saying who is in it, with its full stop.
  def sentence(names: nil) = SegmentSentence.new(organization, rule, names: names).to_s

  # The same without the full stop, for a row in a list.
  def summary(names: nil) = SegmentSentence.new(organization, rule, names: names).summary

  # Emails that were sent to it, newest first.
  def emails
    organization.follower_emails.sent_or_sending.where("follower_emails.targets -> 'segment_ids' @> ?", [ id ].to_json)
  end

  # A copy with the same rule, never a starter.
  def duplicate!
    base = "#{name} copy"
    taken = organization.segments.where("name LIKE ?", "#{Segment.sanitize_sql_like(base)}%").pluck(:name)
    copy_name = ([ base ] + (2..50).map { |n| "#{base} #{n}" }).find { |candidate| taken.exclude?(candidate) } || base
    organization.segments.create!(name: copy_name, rule: tree)
  end

  private

  def tidy_rule
    self.rule = SegmentRules.clean(rule)
  end

  def rule_holds_together
    if SegmentRules.unfinished(organization, rule).any?
      errors.add(:base, "One of the rules is not finished. Choose something in each of its boxes.")
    elsif SegmentRules.loops?(organization, id, rule)
      errors.add(:base, "A segment cannot contain itself. Take out the rule that names a segment built on this one.")
    end
  end

  def note_rule_change
    return unless new_record? || SegmentRules.clean(rule_was) != rule

    self.rule_changed_at = Time.current
  end

  # The people it held and its days were counted under the old rule.
  def start_record_again
    segment_members.delete_all
    segment_days.delete_all
  end
end
