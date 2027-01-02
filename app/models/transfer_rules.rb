# frozen_string_literal: true

# Whether buyers can transfer their own tickets, until when, and whether
# comps can be (1.7 plan §6). The box office answers; a production can have
# its own answers, and a date its own again (transfers_enabled is nil where
# the one above decides).
#
# Disabling it removes only the button. A ticket is never tied to a name,
# and nobody is turned away when you work the door because a ticket was
# transferred.
#
# Where the venue's state doesn't let a ticket's terms limit transferring it
# (OPEN_STATES, and SEASON_STATES for season and subscription tickets), the
# button stays whatever the switch says. From the plan's reading of each
# state's law on 2026-12-13.
class TransferRules
  # Hours before the show a ticket can still be transferred. Two is the
  # default: time for every phone working the door with no connection to
  # learn of the new ticket.
  CUTOFFS = { 0 => "The show starts", 1 => "1 hour before the show", 2 => "2 hours before the show", 24 => "24 hours before the show" }.freeze
  DEFAULT_CUTOFF = 2
  OPEN_STATES = { "CO" => "Colorado", "VA" => "Virginia" }.freeze
  SEASON_STATES = { "NY" => "New York" }.freeze
  # States that ask for a transferable ticket to be offered: said on the page, never enforced.
  NOTE_STATES = {
    "UT" => "Utah law has every ticket transferable, with narrow exceptions.",
    "CT" => "Connecticut law has a transferable ticket offered, unless a venue of 3,500 seats or fewer filed a notice."
  }.freeze
  PARAMS = %i[transfers_enabled transfer_cutoff_hours comp_transfers_enabled].freeze

  attr_reader :enabled, :cutoff_hours, :comps, :source, :state

  # source: :listing, :production, or :profile, whose answers these are.
  def initialize(enabled:, cutoff_hours:, comps:, source: :profile, state: nil)
    @enabled = enabled
    @cutoff_hours = CUTOFFS.key?(cutoff_hours.to_i) ? cutoff_hours.to_i : DEFAULT_CUTOFF
    @comps = comps
    @source = source
    @state = state.to_s.strip.upcase.presence
  end

  def self.for(listing)
    setup = listing.production_ticketing
    record, source = if !listing.transfers_enabled.nil? then [ listing, :listing ]
    elsif setup && !setup.transfers_enabled.nil? then [ setup, :production ]
    else [ TicketingProfile.for(listing.organization), :profile ]
    end
    from(record, source: source, state: listing.show&.location&.state)
  end

  def self.of_profile(profile) = from(profile, source: :profile)

  # A production's own, else the box office's.
  def self.of_setup(setup, profile)
    setup && !setup.transfers_enabled.nil? ? from(setup, source: :production) : of_profile(profile)
  end

  def self.from(record, source:, state: nil)
    new(enabled: record.transfers_enabled != false, cutoff_hours: record.transfer_cutoff_hours || DEFAULT_CUTOFF,
        comps: record.comp_transfers_enabled == true, source: source, state: state)
  end

  # What a settings form sent, as columns. own: false clears a production's
  # or a date's own answers, so the one above decides again.
  def self.attributes_from(raw, own: true)
    return PARAMS.index_with { nil } unless own

    hours = raw[:transfer_cutoff_hours].to_i
    { transfers_enabled: raw[:transfers_enabled] == "1", transfer_cutoff_hours: CUTOFFS.key?(hours) ? hours : DEFAULT_CUTOFF,
      comp_transfers_enabled: raw[:comp_transfers_enabled] == "1" }
  end

  # The states among these locations where the switch can't remove the button.
  def self.open_states(locations)
    states = locations.filter_map { |location| location.state.to_s.strip.upcase.presence }.uniq
    { always: OPEN_STATES.slice(*states).values, seasons: SEASON_STATES.slice(*states).values, notes: NOTE_STATES.slice(*states).values }
  end

  # Does the buyer of this ticket get the button? (Whether the ticket can
  # still be transferred today is TicketTransfers.refusal.)
  def offered_for?(ticket)
    return comps if ticket.ticket_order.channel == "comp"

    enabled || OPEN_STATES.key?(state) || (SEASON_STATES.key?(state) && season_ticket?(ticket))
  end

  # A gift at checkout is a transfer made at purchase.
  def gifts? = enabled || OPEN_STATES.key?(state)

  # The last moment a ticket for this show can be transferred.
  def until_at(show) = show.date_and_time - cutoff_hours.hours

  def open?(show, at: Time.current) = at < until_at(show)

  # "2 hours before the show", or "the show starts".
  def cutoff_words = CUTOFFS.fetch(cutoff_hours).downcase_first

  # What buyers read, in settings (no show) and on an order page (its show).
  def buyer_words(show = nil)
    return "Can't make it? You can transfer a ticket to someone else until #{cutoff_words}." unless show

    "Can't make it? You can transfer a ticket to someone else until #{until_at(show).strftime('%-l:%M %p on %A, %B %-d')}."
  end

  def words
    return "Buyers can't transfer their own tickets." unless enabled

    "Buyers can transfer their own tickets until #{cutoff_words}#{comps ? ', and comps can be transferred too' : ''}."
  end

  private

  def season_ticket?(ticket)
    pass = ticket.ticket_pass || ticket.ticket_pass_holding&.ticket_pass
    pass.present? && pass.kind.in?(%w[season subscription])
  end
end
