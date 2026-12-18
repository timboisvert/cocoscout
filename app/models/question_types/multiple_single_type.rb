# frozen_string_literal: true

module QuestionTypes
  class MultipleSingleType < Base
    def self.key
      "multiple-single"
    end

    def self.label
      "Select Single Option"
    end

    def self.sort_order
      5
    end

    def self.needs_options?
      true
    end

    def self.parse_answer_value(value)
      parsed_value = JSON.parse(value.gsub("=>", ":"))
      # A plain answer that happens to read as a number or a list ("2026") is the answer itself
      parsed_value.is_a?(Hash) ? parsed_value.keys : [ value ]
    rescue JSON::ParserError
      [] # If parsing fails, return an empty array
    end
  end
end

# Register the type
QuestionTypes::Base.register("multiple-single", QuestionTypes::MultipleSingleType)
