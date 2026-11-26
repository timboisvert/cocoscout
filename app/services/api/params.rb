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

    def bool(value, default:)
      return default if value.nil?

      ActiveModel::Type::Boolean.new.cast(value)
    end
  end
end
