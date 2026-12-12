# frozen_string_literal: true

# The Tickets row on the show wizard's Review and create, and the window its
# Edit opens (Tim, 2026-12-12): whether the new date (or each of a recurring
# event's dates) goes on sale on CocoScout, why, and what the manager chose
# for it. There is a row only when the organization has started its own
# ticketing and the production sells tickets on CocoScout.
#
# The rule comes from the production (ProductionTicketing#sells_kind?): the
# box office's event types (Shows, to start), the production's own, or only
# the dates it picks. The manager's choice ("sell" or "skip") is the date's
# own answer, stored when the date is created (#tickets_mode, #pick?).
class NewDateTickets
  CHOICES = %w[sell skip].freeze

  attr_reader :production, :event_type, :choice

  def initialize(production:, event_type:, recurring: false, starts_at: nil, choice: nil, now: Time.current)
    @production = production
    @event_type = event_type.to_s
    @recurring = recurring
    @starts_at = starts_at
    @choice = choice.to_s.presence_in(CHOICES)
    @now = now
  end

  def setup
    @setup ||= production.production_ticketing
  end

  def shown?
    return @shown if defined?(@shown)

    @shown = OpenSections.started?(production.organization, :ticketing) &&
             production.tickets_mode == "cocoscout" && setup&.enabled? == true && tiers.any?
  end

  def recurring? = @recurring
  def manual? = setup&.event_matching == "manual"

  # Where the rule comes from: :box_office, :production (its own event
  # types), or :dates (the dates it picks by hand).
  def rule_source
    return :dates if manual?

    setup&.event_matching == "event_types" ? :production : :box_office
  end

  # By the production's rule, before the date answers for itself.
  def usually_sells?
    shown? && setup.sells_kind?(event_type)
  end

  def sells?
    case choice
    when "sell" then true
    when "skip" then false
    else usually_sells?
    end
  end

  def changed?
    shown? && choice.present? && sells? != usually_sells?
  end

  # The new show's own answer (Show#tickets_mode) when it's created: sold
  # here though its kind isn't, or kept out though it is. A production that
  # picks its dates by hand gets the date picked instead (#pick?), so its
  # list of dates stays the one place they're chosen.
  def tickets_mode
    return nil unless changed?
    return "none" unless sells?

    manual? ? nil : "cocoscout"
  end

  def pick? = changed? && sells? && manual?

  # ---- The row

  def headline
    return "#{sale_sentence}." if sells?
    return "Tickets won't be sold for #{these_dates}." if changed? || manual?

    recurring? ? "Tickets won't be sold for these dates, because they're #{kinds}." : "Tickets won't be sold for this date, because it's #{EventTypeWords.with_article(event_type)}."
  end

  def reason
    if changed? && sells?
      return "You chose to sell tickets for #{these_dates}." if manual?

      "You chose to sell tickets for #{these_dates}. The other #{kinds} of #{name} still aren't sold."
    elsif changed?
      "You chose not to sell tickets for #{these_dates}. The other #{kinds} of #{name} still go on sale."
    elsif sells?
      [ "#{name} sells tickets for its #{sold_kinds}.", first_date_note ].compact.join(" ")
    elsif manual?
      "#{name} sells tickets only for the dates you choose."
    elsif sold_kinds.blank?
      "No kind of event goes on sale on its own for #{name}."
    else
      "#{name} sells tickets for its #{sold_kinds} only."
    end
  end

  # ---- The window

  def window_title = "Tickets for #{these_dates}"

  def window_intro
    it = recurring? ? "them" : "it"
    if usually_sells?
      "#{name} sells tickets for its #{sold_kinds}, so #{this_one} #{recurring? ? 'go' : 'goes'} on sale unless you choose not to sell #{it}."
    elsif manual?
      "#{name} sells tickets only for the dates you choose, so #{this_one} won't be sold unless you choose to sell #{it}."
    elsif sold_kinds.blank?
      "No kind of event goes on sale on its own for #{name}, so #{this_one} won't be sold unless you choose to sell #{it}."
    else
      "#{name} sells tickets for its #{sold_kinds} only, so #{this_one} won't be sold unless you choose to sell #{it}."
    end
  end

  def skip_words
    subject = recurring? ? "These #{kinds} aren't" : "This #{kind} isn't"
    subject = recurring? ? "These dates aren't" : "This date isn't" if manual?
    return "#{subject} listed on CocoScout. The other #{kinds} of #{name} still go on sale." if usually_sells?
    return "#{subject} listed, the same as the dates you haven't chosen." if manual?

    "#{subject} listed, the same as the other #{kinds} of #{name}."
  end

  def sell_words = "#{sale_sentence}."

  def usual_tag = manual? ? "Usual for its dates" : "Usual for its #{kinds}"

  def rule_words
    case rule_source
    when :dates then "This changes #{these_dates} only. #{name} sells only the dates you choose."
    when :production then "This changes #{these_dates} only. #{name} has event types of its own, and they #{usually_sells? ? 'include' : "don't include"} #{kinds}."
    else "This changes #{these_dates} only. #{name} uses your box office's event types, and they #{usually_sells? ? 'include' : "don't include"} #{kinds}."
    end
  end

  def rule_button
    case rule_source
    when :dates then "Choose the dates for #{name}"
    when :production then "Change the event types for #{name}"
    else "Change your box office's event types"
    end
  end

  private

  def name = production.name
  def kind = EventTypeWords.word(event_type)
  def kinds = EventTypeWords.plural(event_type)
  def these_dates = recurring? ? "these dates" : "this date"
  def sold_kinds = EventTypeWords.plural_sentence(setup.event_types)

  def tiers
    @tiers ||= setup ? setup.ticket_tiers.active.to_a : []
  end

  def this_one
    return "these #{manual? ? 'dates' : kinds}" if recurring?

    when_words = @starts_at ? " on #{@starts_at.strftime('%A, %B %-d, %Y at %-I:%M %p')}" : ""
    "this #{manual? ? 'date' : kind}#{when_words}"
  end

  def sale_sentence
    who = recurring? ? "Each #{kind}" : "This #{kind}"
    "#{who} goes on sale on CocoScout #{timing}, at #{prices}"
  end

  def timing
    return "right away" unless setup.schedule_mode == "relative"

    days = setup.opens_days_before
    return "right away" if !recurring? && @starts_at && @starts_at - days.days <= @now

    "#{days} #{'day'.pluralize(days)} before it starts"
  end

  # A recurring event's first date may already be inside the sale window.
  def first_date_note
    return unless recurring? && setup.schedule_mode == "relative" && @starts_at
    return unless @starts_at - setup.opens_days_before.days <= @now

    "The first is less than #{setup.opens_days_before} #{'day'.pluralize(setup.opens_days_before)} off, so it goes on sale right away."
  end

  def prices
    tiers.map { |tier| "#{tier.name} #{ActiveSupport::NumberHelper.number_to_currency(tier.price_cents / 100.0)}" }.to_sentence
  end
end
