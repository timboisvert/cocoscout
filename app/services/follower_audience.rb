# frozen_string_literal: true

# Who an email to followers goes to (newsletters plan, step 6). The composer
# includes and leaves out:
#
#   include    lists, segments, people who bought tickets to a production,
#              and the ready-made audiences (READY)
#   leave out  lists, segments, anyone who already has tickets to a show in
#              this email, and anyone emailed in the last N days
#
# Everyone is counted once. Only people on one of the organization's lists
# are ever emailed (a buyer who ticked no box is not), and anyone
# unsubscribed, bounced, or complained, here or anywhere on CocoScout, is
# left out last. A second send of an earlier email goes to the people that
# one reached who didn't open it.
#
# What it reads from the email's `targets`:
#   list_ids, segment_ids, bought_production_ids, ready, follower_ids
#   exclude_list_ids, exclude_segment_ids, exclude_has_tickets, exclude_emailed_days,
#   exclude_quiet, exclude_follower_ids
#
# `follower_ids` are single people added by name (still only people on one
# of the lists), and `exclude_follower_ids` are single people left out.
# Leaving out always wins over sending to.
#
# The page that chooses the audience shows this same arithmetic
# (`arithmetic`), and `reason_for` says why one person is in or out, so the
# number on the Send button is the number this class sends to.
class FollowerAudience
  # key => [name, the line under it]
  READY = {
    "everyone" => [ "Everyone", "Everyone on any of your lists" ],
    "came" => [ "Came to a show", "Anyone who bought tickets" ],
    "lapsed" => [ "Hasn't been back in 90 days", "Bought tickets before, and not in the last 90 days" ],
    "new" => [ "New since your last email", "Joined after the last email you sent" ]
  }.freeze
  EMAILED_DAYS = [ 3, 7, 14, 30 ].freeze
  LAPSED_AFTER = 90.days

  # What a ready-made audience says of one person in it, after their name.
  READY_BECAUSE = {
    "everyone" => "is on one of your lists", "came" => "bought tickets", "lapsed" => "hasn't been back in 90 days",
    "new" => "joined since your last email"
  }.freeze

  # One line of the arithmetic: its words, the number (negative when it
  # takes people away), and what it is (:part, :overlap, :added, :out,
  # :unreachable, or :total).
  Line = Struct.new(:words, :count, :kind)

  def initialize(follower_email)
    @email = follower_email
    @organization = follower_email.organization
    @targets = follower_email.targets || {}
  end

  # Each thing included, in order: [name, follower ids].
  def parts = part_rows.map { |name, ids, _because| [ name, ids ] }

  # Each thing left out, in order: [words, follower ids].
  def exclusions = exclusion_rows.map { |words, ids, _because| [ words, ids ] }

  def emailed_days
    @targets["exclude_emailed_days"].to_i.presence_in(EMAILED_DAYS)
  end

  # The single people added by name: followers on one of the lists.
  def added_ids
    @added_ids ||= begin
      ids = Array(@targets["follower_ids"]).map(&:to_i).select(&:positive?)
      ids.empty? || @email.resend_of ? [] : on_a_list.where(id: ids).pluck(:id)
    end
  end

  # Everyone the email names once what it leaves out is gone, emailable or
  # not.
  def named
    ids = (parts.flat_map(&:last) + added_ids).uniq - exclusions.flat_map(&:last)
    @organization.followers.where(id: ids)
  end

  def recipients
    named.emailable
  end

  def recipient_count
    @recipient_count ||= recipients.count
  end

  def left_out_count
    named.count - recipient_count
  end

  # For the send window: [[name, count], ...] where each later row counts
  # only people not already counted.
  def breakdown
    seen = Set.new
    rows = parts.map do |name, ids|
      fresh = ids.reject { |id| seen.include?(id) }
      row = [ "#{name}#{', not already counted' if seen.any?}", fresh.size ]
      seen.merge(ids)
      row
    end
    rows << [ "Added by name#{', not already counted' if seen.any?}", added_ids.count { |id| !seen.include?(id) } ] if added_ids.any?
    rows
  end

  # And what each exclusion took away from them: [[words, count], ...].
  def left_out_rows
    remaining = (parts.flat_map(&:last) + added_ids).to_set
    exclusions.map do |words, ids|
      gone = ids.select { |id| remaining.include?(id) }
      remaining.subtract(gone)
      [ words, gone.size ]
    end
  end

  # The sum the Send to step shows: each thing sent to with everyone in it,
  # what is taken off for people in more than one, the people added by
  # name, each thing left out with what it took away, the people who can't
  # be emailed, and who is left. The last line is `recipient_count`.
  def arithmetic
    lines = parts.map { |name, ids| Line.new(name, ids.size, :part) }
    union = parts.flat_map(&:last).to_set
    overlap = parts.sum { |_, ids| ids.size } - union.size
    lines << Line.new(parts.size > 2 ? "In more than one, counted once" : "In both, counted once", -overlap, :overlap) if overlap.positive?
    if added_ids.any?
      fresh = added_ids.reject { |id| union.include?(id) }
      words = if fresh.size == added_ids.size then "Added by name" elsif fresh.empty? then "Added by name, already counted" else "Added by name, not already counted" end
      lines << Line.new(words, fresh.size, :added)
      union.merge(fresh)
    end
    exclusions.each do |words, ids|
      gone = ids.select { |id| union.include?(id) }
      union.subtract(gone)
      lines << Line.new(words, -gone.size, :out)
    end
    unreachable = union.size - recipient_count
    lines << Line.new("Unsubscribed or bounced", -unreachable, :unreachable) if unreachable.positive?
    lines << Line.new("Will get it", recipient_count, :total)
  end

  # Whether one follower gets this email, and why, as the words that follow
  # the follower's name: [true, "is on the VIPs list"] or
  # [false, "unsubscribed"]. What can't be changed here comes first.
  def reason_for(follower)
    return [ false, "unsubscribed" ] if follower.status == "unsubscribed"
    return [ false, "has an address that bounced, or marked an email as spam" ] unless follower.emailable?

    out = exclusion_rows.find { |_, ids, _| ids.include?(follower.id) }
    return [ false, out.last ] if out

    part = part_rows.find { |_, ids, _| ids.include?(follower.id) }
    return [ true, part.last ] if part
    return [ true, "was added by name" ] if added_ids.include?(follower.id)

    [ false, "is not in anything this email is sent to" ]
  end

  # The names, before sending: who it goes to, by name then address.
  def names(limit: 500)
    recipients.order(Arel.sql("LOWER(COALESCE(NULLIF(followers.name, ''), followers.email))")).limit(limit)
  end

  private

  # [name, follower ids, what it says of one person in it]
  def part_rows
    @part_rows ||= if @email.resend_of
      [ [ "Didn't open “#{@email.resend_of.subject}”", unopened_ids, "got “#{@email.resend_of.subject}” and didn't open it" ] ]
    else
      rows = []
      Array(@targets["ready"]).each { |key| rows << [ READY[key].first, ready_ids(key), READY_BECAUSE[key] ] if READY.key?(key) }
      @email.lists.active.main_first.each { |list| rows << [ "#{list.name} list", list.followers.pluck(:id), "is on the #{list.name} list" ] }
      @email.segments.order(:name).each { |segment| rows << [ segment.name, segment.followers.pluck(:id), "is in #{segment.name}" ] }
      bought_productions.each { |production| rows << [ "Bought tickets to #{production.name}", bought_ids([ production.id ]), "bought tickets to #{production.name}" ] }
      rows
    end
  end

  def exclusion_rows
    @exclusion_rows ||= begin
      rows = []
      excluded_lists.each { |list| rows << [ "On the #{list.name} list", list.followers.pluck(:id), "is on the #{list.name} list, which is left out" ] }
      excluded_segments.each { |segment| rows << [ "In #{segment.name}", segment.followers.pluck(:id), "is in #{segment.name}, which is left out" ] }
      rows << [ "Already has tickets to a show in this email", ticket_holder_ids, "already has tickets to a show in this email" ] if @targets["exclude_has_tickets"] && @email.shows.any?
      rows << [ "Got an email in the last #{emailed_days} days", emailed_ids, "got an email from you in the last #{emailed_days} days" ] if emailed_days
      rows << [ "Hasn't opened an email in six months", FollowerGrowth.new(@organization).quiet_ids, "hasn't opened an email in six months" ] if @targets["exclude_quiet"]
      rows << [ "Left out by name", excluded_follower_ids, "was left out by name" ] if excluded_follower_ids.any?
      rows
    end
  end

  def excluded_follower_ids
    @excluded_follower_ids ||= begin
      ids = Array(@targets["exclude_follower_ids"]).map(&:to_i).select(&:positive?)
      ids.empty? || @email.resend_of ? [] : @organization.followers.where(id: ids).pluck(:id)
    end
  end

  def on_a_list
    @organization.followers.where(id: MailingListMembership.where(mailing_list_id: @organization.mailing_lists.active.select(:id)).select(:follower_id))
  end

  def tickets
    FollowerSource.joins(:follower).where(followers: { organization_id: @organization.id }, kind: "checkout")
  end

  def ready_ids(key)
    case key
    when "everyone" then on_a_list.pluck(:id)
    when "came" then on_a_list.where(id: tickets.select(:follower_id)).pluck(:id)
    when "lapsed"
      on_a_list.where(id: tickets.group(:follower_id).having("MAX(follower_sources.occurred_at) < ?", LAPSED_AFTER.ago).select(:follower_id)).pluck(:id)
    when "new"
      last = @organization.follower_emails.newsletters.where.not(sent_at: nil).where.not(id: @email.id).maximum(:sent_at)
      (last ? on_a_list.where("followers.created_at > ?", last) : on_a_list).pluck(:id)
    end
  end

  def bought_productions
    @organization.productions.where(id: Array(@targets["bought_production_ids"]).map(&:to_i)).order(:name)
  end

  def bought_ids(production_ids)
    on_a_list.where(id: tickets.where(production_id: production_ids).select(:follower_id)).pluck(:id)
  end

  def excluded_lists
    @organization.mailing_lists.where(id: Array(@targets["exclude_list_ids"]).map(&:to_i)).order(:name)
  end

  def excluded_segments
    @organization.segments.where(id: Array(@targets["exclude_segment_ids"]).map(&:to_i)).order(:name)
  end

  # Followers whose own purchase, here, was for one of the email's dates.
  def ticket_holder_ids
    tickets.where(show_id: @email.shows.map(&:id)).distinct.pluck(:follower_id)
  end

  def emailed_ids
    @organization.followers.where(last_emailed_at: emailed_days.days.ago..).pluck(:id)
  end

  # The earlier email's copies that went and were never opened, to people
  # who still follow.
  def unopened_ids
    @email.resend_of.follower_email_deliveries.went.where(opened_at: nil).where.not(follower_id: nil).pluck(:follower_id)
  end
end
