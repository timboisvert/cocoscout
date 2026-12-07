# frozen_string_literal: true

# The numbers beside a segment's rule (the builder, and a segment's page):
# how many people the whole rule picks, how many of them can be emailed, how
# many each part picks by itself, and how many are left after each top-level
# part in turn. Each is one COUNT on the rule's own query (SegmentQuery).
class SegmentCounts
  def initialize(organization, rule, inside: nil)
    @organization = organization
    @query = SegmentQuery.new(organization, rule, inside: inside)
    @rule = @query.rule
    @sentence = SegmentSentence.new(organization, @rule)
  end

  attr_reader :query

  # Everyone following the organization.
  def following = @following ||= @query.following.count

  # Everyone the rule picks, whether or not they can be emailed.
  def total = @total ||= @query.followers.count

  # Those of them an email can go to: still subscribed, and never bounced
  # or complained anywhere.
  def emailable = @emailable ||= @query.followers.emailable.count

  # { "0" => 412, "1" => 1031, "1.0" => 640, ... }: each condition's and
  # each group's own count, by where it sits in the rule.
  def by_part
    @by_part ||= paths(@rule).index_with { |path| @query.followers_at(path).count }
  end

  # The top-level parts in order: what each says, how many it picks by
  # itself, and how many are left once it and the ones before it apply.
  def steps
    @steps ||= Array(@rule["conditions"]).each_with_index.map do |node, index|
      last = index == @rule["conditions"].size - 1
      { label: @sentence.label(node), own: by_part[index.to_s], left: last ? total : @query.followers_after(index + 1).count }
    end
  end

  def sentence = @sentence.to_s

  def to_h
    { total: total, emailable: emailable, following: following, match: @rule["match"], parts: by_part, steps: steps, sentence: sentence }
  end

  private

  def paths(group, prefix = nil)
    Array(group["conditions"]).each_with_index.flat_map do |node, index|
      path = [ prefix, index ].compact.join(".")
      SegmentRules.group?(node) ? [ path ] + paths(node, path) : [ path ]
    end
  end
end
