# frozen_string_literal: true

module Api
  # Reading the shapes the API's writes share.
  module Params
    module_function

    # tickets: [{ ticket_type_id: 912, quantity: 2 }] → { 912 => 2 }
    def quantities(body)
      rows = body[:tickets]
      unless rows.is_a?(Array) && rows.any?
        raise PublicApi::V1::BaseController::Error.new("missing_parameter", "tickets is required: a list like [{ \"ticket_type_id\": 912, \"quantity\": 2 }].",
                                                       status: :bad_request)
      end

      rows.each_with_object(Hash.new(0)) do |row, all|
        row = row.respond_to?(:to_unsafe_h) ? row.to_unsafe_h : row.to_h
        id = row["ticket_type_id"] || row[:ticket_type_id]
        quantity = (row["quantity"] || row[:quantity] || 1).to_i
        unless id.to_s.match?(/\A\d+\z/) && quantity.between?(1, 100)
          raise PublicApi::V1::BaseController::Error.new("bad_parameter", "Each ticket needs a ticket_type_id and a quantity from 1 to 100.", status: :bad_request)
        end

        all[id.to_i] += quantity
      end
    end

    # A Pay what you can line's amount_cents: what the buyer pays for each
    # ticket (one amount for the order); nil when no line gives one.
    # A sale made elsewhere says price_cents (keys:).
    def amount_cents(body, keys: %w[amount_cents])
      amounts = Array(body[:tickets]).filter_map do |row|
        row = row.respond_to?(:to_unsafe_h) ? row.to_unsafe_h : row.to_h
        key = keys.find { |k| !(row[k] || row[k.to_sym]).nil? }
        next unless key

        value = row[key] || row[key.to_sym]
        unless value.to_s.match?(/\A\d+\z/)
          raise PublicApi::V1::BaseController::Error.new("bad_parameter", "#{key} is a whole number of cents, like 2000 for $20.00.", status: :bad_request)
        end

        value.to_i
      end
      # One amount for the order: two lines that say different amounts are
      # refused, never the first one taken.
      if amounts.uniq.size > 1
        raise PublicApi::V1::BaseController::Error.new("bad_parameter", "An order has one #{keys.first} for each ticket: send the same amount on every line.", status: :bad_request)
      end

      amounts.first
    end

    LOCATION_FIELDS = %i[name address1 address2 city state postal_code notes].freeze

    # A location's own fields, from a request body or a location: { … } inside one.
    def location_attributes(given)
      LOCATION_FIELDS.each_with_object({}) { |field, attrs| attrs[field] = given[field].to_s.squish.presence if given.key?(field) }
    end

    def bool(value, default:)
      return default if value.nil?

      ActiveModel::Type::Boolean.new.cast(value)
    end
  end
end
