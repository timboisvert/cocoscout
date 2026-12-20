# frozen_string_literal: true

module PublicApi
  module V1
    # Ticket types live on a production's ticketing (every date that follows
    # it gets them) or on one date with its own prices: never one ticket at
    # a time (the ticketing cascade: box office, then production, then date).
    class TicketTypesController < BaseController
      FIELDS = %i[name description price_cents quantity hidden unlock_code min_per_order max_per_order sells_at].freeze

      # POST /v1/ticket_types { production_id | show_id, name, price_cents, quantity, ... }
      # pricing: "pay_what_you_can" (Pay what you can, Tim 2026-12-19) prices
      # the production or the date that way: its one ticket, at minimum_cents
      # (0 or none for no minimum), and its fixed types are put away.
      def create
        return create_pay_what_you_can if body[:pricing].to_s == "pay_what_you_can"

        owner = if body[:production_id].present? then production_ticketing(body[:production_id])
        elsif body[:show_id].present? then own_priced_listing(body[:show_id])
        else raise Error.new("missing_parameter", "production_id or show_id is required.", status: :bad_request)
        end
        tier = nil
        TicketTier.transaction do
          # A fixed-price type on dates priced Pay what you can prices them
          # at a fixed price again: its fixed types come back, and this one
          # joins them. Never both ways at once.
          PricingWay.switch!(owner, to: "fixed") if owner.ticket_tiers.active.pay_what_you_can.exists?
          tier = owner.ticket_tiers.new(position: owner.ticket_tiers.maximum(:position).to_i + 1)
          tier.assign_attributes(attributes)
          tier.save!
        end
        after_change(tier)
        render_one present(tier), status: :created
      rescue PricingWay::Error => e
        raise Error.new("pay_what_you_can", e.message)
      end

      def update
        tier = find_tier
        if body.key?(:pricing) && body[:pricing].to_s != (tier.pay_what_you_can? ? "pay_what_you_can" : "fixed")
          raise Error.new("pricing_is_the_ways", "A ticket type keeps its pricing. To price these dates the other way, create a ticket type with pricing: \"#{tier.pay_what_you_can? ? 'fixed' : 'pay_what_you_can'}\".")
        end
        tier.update!(attributes.merge(minimum_attributes(tier)))
        after_change(tier)
        render_one present(tier)
      end

      # Gone, or archived when tickets were sold on it (they keep their type).
      def destroy
        tier = find_tier
        TicketTier.transaction do
          # The Pay what you can ticket removed: its dates are priced at a
          # fixed price again, with the fixed types they had.
          PricingWay.switch!(tier.production_ticketing || tier.ticket_listing, to: "fixed") if tier.pay_what_you_can? && tier.live?
          tier.retire!
        end
        after_change(tier)
        render_one({ id: tier.id, deleted: true })
      rescue PricingWay::Error => e
        raise Error.new("pay_what_you_can", e.message)
      end

      private

      def create_pay_what_you_can
        owner = if body[:production_id].present? then production_ticketing(body[:production_id])
        elsif body[:show_id].present? then own_priced_listing(body[:show_id])
        else raise Error.new("missing_parameter", "production_id or show_id is required.", status: :bad_request)
        end
        # The minimum is read before anything changes, and a refusal later
        # undoes the switch: a refused call leaves the dates as they were.
        minimum = minimum_attributes(nil)
        tier = nil
        TicketTier.transaction do
          PricingWay.switch!(owner, to: "pay_what_you_can")
          tier = owner.ticket_tiers.active.pay_what_you_can.first
          tier.update!(attributes.except(:price_cents).merge(minimum))
        end
        after_change(tier)
        render_one present(tier), status: :created
      rescue PricingWay::Error => e
        raise Error.new("pay_what_you_can", e.message)
      end

      # A Pay what you can ticket's minimum: 0 (or null) for none, else $1.00 or more.
      # tier: nil when the Pay what you can ticket is about to be made.
      def minimum_attributes(tier)
        return {} unless tier.nil? || tier.pay_what_you_can?

        cents = body.key?(:minimum_cents) ? body[:minimum_cents] : (body[:price_cents] if body.key?(:price_cents))
        return {} if cents.nil? && !body.key?(:minimum_cents)

        raise Error.new("invalid_minimum", "minimum_cents is 0 for no minimum, or 100 ($1.00) or more.") unless cents.nil? || cents.to_s.match?(/\A\d+\z/)

        cents = cents.to_i
        raise Error.new("invalid_minimum", "minimum_cents is 0 for no minimum, or 100 ($1.00) or more.") if cents.negative? || (cents.positive? && cents < TicketTier::PWYC_LEAST_PAID_CENTS)

        { price_cents: cents }
      end

      def attributes
        FIELDS.each_with_object({}) { |field, attrs| attrs[field] = body[field] if body.key?(field) }
      end

      def production_ticketing(production_id)
        production = current_organization.productions.find(production_id)
        production.production_ticketing ||
          raise(Error.new("not_ticketed", "#{production.name} isn't set up for tickets. Start it selling first (PUT /v1/productions/#{production.id}/ticketing)."))
      end

      def own_priced_listing(show_id)
        show = Show.where(production_id: current_organization.productions.select(:id)).find(show_id)
        listing = show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets."))
        if listing.inherits_tiers && listing.production_ticketing
          raise Error.new("uses_production_prices",
                          "That date uses #{listing.production.name}'s ticket types. Change them on the production, or give the date its own prices first (PUT /v1/shows/#{show.id}/ticketing with own_prices: true).")
        end
        listing
      end

      def find_tier
        tier = TicketTier.left_joins(:ticket_listing, :production_ticketing)
                         .where("ticket_listings.organization_id = :org OR production_ticketings.production_id IN (:productions)",
                                org: current_organization.id, productions: current_organization.productions.select(:id))
                         .find(params[:id])
        own_priced_listing(tier.ticket_listing.show_id) if tier.ticket_listing && tier.source_tier_id.present?
        tier
      end

      # A production's types reach every date that follows it.
      def after_change(tier)
        ProductionTicketingSync.sync_all!(tier.production_ticketing) if tier.production_ticketing
      end

      def present(tier)
        { id: tier.id, name: tier.name, description: tier.description.presence, pricing: tier.pay_what_you_can? ? "pay_what_you_can" : "fixed",
          price_cents: tier.price_cents, minimum_cents: (tier.price_cents if tier.pay_what_you_can?),
          pay_what_you_can: (Api::Presenters.pay_what_you_can(tier.ticket_listing ? PricingOptions.for(tier.ticket_listing) : PricingOptions.for_production(tier.production_ticketing)) if tier.pay_what_you_can?),
          quantity: tier.quantity,
          hidden: tier.hidden == true, sold_where: tier.sells_at, archived: tier.archived_at.present?,
          production_id: tier.production_ticketing&.production_id, show_id: tier.ticket_listing&.show_id }
      end
    end
  end
end
