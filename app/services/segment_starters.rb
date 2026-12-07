# frozen_string_literal: true

# The segments every organization starts with. Each is an ordinary Segment
# row (`starter_key`), so it can be opened, changed, renamed, duplicated, or
# removed like any other.
#
#   SegmentStarters.ensure!(organization)   makes them the first time only;
#                                           a starter someone removed stays
#                                           removed
#   SegmentStarters.restore!(organization)  "Put the starters back": makes
#                                           the ones that are missing, and
#                                           never touches one that is there
#
# The keys "everyone", "came", "lapsed", and "new" are the same as the
# ready-made choices an email could be sent to before (FollowerAudience::READY),
# and each picks the same people.
module SegmentStarters
  ALL = {
    "everyone" => [ "Everyone", { "match" => "all", "conditions" => [] } ],
    "came" => [ "Came to a show", { "match" => "all", "conditions" => [ { "type" => "bought", "target" => "any", "when" => "ever" } ] } ],
    "regulars" => [ "Regulars", { "match" => "all", "conditions" => [
      { "type" => "times_at_least", "count" => 3, "target" => "any", "when" => "within", "amount" => 12, "unit" => "months" } ] } ],
    "lapsed" => [ "Hasn't been back", { "match" => "all", "conditions" => [
      { "type" => "last_bought", "when" => "not_within", "amount" => 90, "unit" => "days" } ] } ],
    "first_time" => [ "First time lately", { "match" => "all", "conditions" => [
      { "type" => "first_bought", "when" => "within", "amount" => 30, "unit" => "days" } ] } ],
    "new" => [ "New since your last email", { "match" => "all", "conditions" => [ { "type" => "followed", "when" => "since_last_email" } ] } ]
  }.freeze

  module_function

  def ensure!(organization)
    return [] if organization.segment_starters_at.present?

    made = restore!(organization)
    organization.update_column(:segment_starters_at, Time.current)
    made
  end

  # The keys of the starters this organization doesn't have right now.
  def missing(organization)
    ALL.keys - organization.segments.starters.pluck(:starter_key)
  end

  # "Put the starters back": makes the missing ones and returns their keys.
  def restore!(organization)
    keys = missing(organization)
    make!(organization.id => keys)
    keys
  end

  # Every organization in the list that was never given its starters gets
  # them, by id alone (the migration that first makes them runs this).
  def make_for_ids!(organization_ids)
    organization_ids.each_slice(200) do |slice|
      ids = Organization.where(id: slice, segment_starters_at: nil).pluck(:id)
      next if ids.empty?

      have = Segment.where(organization_id: ids).where.not(starter_key: nil).pluck(:organization_id, :starter_key).group_by(&:first)
      make!(ids.index_with { |id| ALL.keys - have.fetch(id, []).map(&:last) })
      Organization.where(id: ids, segment_starters_at: nil).update_all(segment_starters_at: Time.current)
    end
  end

  # { organization id => keys to make }. Safe to run twice, and from two
  # places at once: the database allows one of each per organization.
  def make!(keys_by_organization)
    now = Time.current
    rows = keys_by_organization.flat_map do |organization_id, keys|
      keys.map do |key|
        name, rule = ALL.fetch(key)
        { organization_id: organization_id, name: name, rule: rule, starter_key: key, rule_changed_at: now, created_at: now, updated_at: now }
      end
    end
    Segment.insert_all(rows, unique_by: :index_segments_one_starter_per_organization) if rows.any?
  end

  # Starters after an organization's own segments, in the order above.
  def place(segment) = ALL.keys.index(segment.starter_key) || -1

  # The starter that picks the people a ready-made choice did, if the
  # organization still has it.
  def for_ready(organization, ready_key)
    organization.segments.find_by(starter_key: ready_key.to_s)
  end
end
