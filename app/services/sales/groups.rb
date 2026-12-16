# frozen_string_literal: true

module Sales
  # Which program a lead belongs in, guessed from what its sheet says about
  # it. Some will be in the wrong one; a person can move any lead. No
  # program means held: universities and city venues purchase through a
  # formal process, and arenas have long contracts with a national seller.
  module Groups
    HELD = /\barenas?\b|\bstadium|ticketmaster|\baxs\b|\betix\b|universit|\bcollege|\bmunicipal|\bcounty\b|\bcity of\b|symphon|\bopera\b|philharmonic|orchestra/i
    HELD_ADDRESS = /\.(edu|gov|us)\z/i
    WORDS = {
      "comedy" => /comedy|improv|cabaret|burlesque|open mic|stand-?up|\bdrag\b|sketch/i,
      "community" => /community|youth|children|\bkids\b|players\b|\bcivic\b|little theat|school/i,
      "professional" => /theat|\bdance\b|ballet|festival|repertory|producer|production compan/i,
      "venues" => /venue|arts center|performing arts|music|\bclub\b|\bhall\b|auditorium|event|lounge|gallery/i
    }.freeze
    # "Performing arts center" and "theater" words overlap; an arts center is a venue.
    VENUE_FIRST = /arts cent|music (room|venue|hall)|event (space|venue)|\bvenue\b/i

    module_function

    def guess(kind:, name:, email: nil, notes: nil)
      [ "#{kind} #{name}", notes.to_s ].each do |text|
        return nil if text.match?(HELD) || email.to_s.match?(HELD_ADDRESS)

        key = WORDS["comedy"].match?(text) ? "comedy" : (VENUE_FIRST.match?(text) ? "venues" : nil)
        key ||= WORDS.find { |_, words| words.match?(text) }&.first
        return key if key
      end
      nil
    end

    # Most community theaters are nonprofits, so they start marked as one.
    def nonprofit?(key, text) = key == "community" || text.to_s.match?(/non-?profit|501\s?\(?c/i)
  end
end
