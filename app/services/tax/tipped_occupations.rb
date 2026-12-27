# frozen_string_literal: true

module Tax
  # The IRS's codes for occupations that receive tips (TTOC, box 1c of the
  # 1099-NEC from tax year 2026), from irs.gov/TTOC as read on 2026-12-26:
  # the ones a theater, its bar, or a performer can be. Tips earned in work
  # the IRS doesn't list go under 000, and someone reading their 1099 can't
  # take the deduction for tips on those.
  module TippedOccupations
    NOT_LISTED = "000"
    CODES = {
      "101" => "Bartender",
      "102" => "Wait staff",
      "103" => "Food or beverage server, outside a restaurant",
      "104" => "Bar back, busser, or bar helper",
      "109" => "Host, in a restaurant or lounge",
      "205" => "Dancer",
      "206" => "Musician or singer",
      "207" => "Disc jockey",
      "208" => "Entertainer or performer",
      "209" => "Digital content creator",
      "210" => "Usher, lobby attendant, or ticket taker",
      "211" => "Coat check or dressing room attendant",
      NOT_LISTED => "Work that isn't on the IRS's list"
    }.freeze
    # The form has room for two.
    MOST = 2

    module_function

    def name_for(code)
      CODES.fetch(code, code)
    end

    # "101, Bartender"
    def options
      CODES.map { |code, name| [ "#{code}, #{name}", code ] }
    end

    # Only codes on the list, each once, at most two.
    def clean(codes)
      Array(codes).map(&:to_s).select { |code| CODES.key?(code) }.uniq.first(MOST)
    end
  end
end
