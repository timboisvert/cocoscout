# frozen_string_literal: true

module Manage
  # What the Issue a gift certificate and Issue a batch windows share: what
  # each one is worth (an amount or a number of tickets), when it expires,
  # and what it's good for.
  module GiftCertificateParams
    extend ActiveSupport::Concern

    class Invalid < StandardError; end

    private

    # { amount_cents: } or { tickets: }, from "worth" (amount or tickets).
    def worth_params
      if params[:worth] == "tickets"
        tickets = params[:tickets].to_i
        raise Invalid, "Enter how many tickets each one is worth, from 1 to 50." unless tickets.between?(1, 50)

        { tickets: tickets }
      else
        cents = dollars_to_cents(params[:amount])
        raise Invalid, "Enter the amount each one is worth." unless cents&.positive?

        { amount_cents: cents }
      end
    end

    # The day they expire, typed as June 30, 2027 or 2027-06-30. The field
    # arrives filled with the box office's default; emptied, they never expire.
    def expires_on_param
      raw = params[:expires_on].to_s.strip
      return nil if raw.blank? || raw.casecmp?("never")

      date = begin
        Date.parse(raw)
      rescue Date::Error
        raise Invalid, "#{raw} doesn't look like a date. Enter the day they expire, such as June 30, 2027."
      end
      raise Invalid, "The day they expire has to be after today." unless date > Date.current

      date
    end

    def dollars_to_cents(raw)
      amount = raw.to_s.delete("$,").strip
      amount.empty? ? nil : (BigDecimal(amount) * 100).round.to_i
    rescue ArgumentError
      nil
    end

    # "Only these": productions[<id>][all]=1 means every date of it;
    # productions[<id>][listing_ids][] names some dates. Only this
    # organization's productions and dates count.
    def good_for_rows
      return [] unless params[:good_for] == "some"

      raw = params[:productions]
      return [] unless raw.respond_to?(:each_pair)

      production_ids = Current.organization.productions.where(id: raw.keys.map(&:to_i)).pluck(:id)
      raw.each_pair.flat_map do |production_id, choice|
        next [] unless production_ids.include?(production_id.to_i) && choice.respond_to?(:[])

        listing_ids = Current.organization.ticket_listings.where(production_id: production_id.to_i, id: Array(choice[:listing_ids]).map(&:to_i)).pluck(:id)
        if listing_ids.any?
          listing_ids.map { |listing_id| { production_id: production_id.to_i, ticket_listing_id: listing_id } }
        elsif choice[:all] == "1"
          [ { production_id: production_id.to_i } ]
        else
          []
        end
      end
    end

    def good_for_rows!
      rows = good_for_rows
      if params[:good_for] == "some" && rows.empty?
        raise Invalid, "Choose at least one production or date they're good for, or make them good for any show."
      end

      rows
    end
  end
end
