# frozen_string_literal: true

module PublicApi
  module V1
    # The box office itself: whether it's open, its address, and what every
    # production and date uses unless it says otherwise (the ticketing
    # cascade: box office, then production, then date). The tax rule is read
    # here and set in Money settings.
    class BoxOfficeController < BaseController
      # GET /v1/box_office
      def show
        render_one Api::Presenters.box_office(current_organization)
      end

      # PUT /v1/box_office
      # { open, slug, fees, price_display, max_per_order, support_email,
      #   welcome_line, reminder_days_before, refund_policy,
      #   refund_window_hours, refund_policy_note }
      def update
        raise Error.new("read_only", "The tax rule is read-only here. Set it in Money settings.") if body.key?(:tax)

        profile = TicketingProfile.for(current_organization)
        attrs = {}
        attrs[:enabled] = Api::Params.bool(body[:open], default: profile.enabled) if body.key?(:open)
        attrs[:slug] = body[:slug].to_s if body.key?(:slug)
        attrs[:default_fee_mode] = Api::TicketingSetup.fee_mode(body[:fees]) || raise(Error.new("bad_parameter", "fees is buyer or organization.", status: :bad_request)) if body.key?(:fees)
        attrs[:default_max_per_order] = body[:max_per_order].to_i if body.key?(:max_per_order)
        attrs[:reminder_days_before] = body[:reminder_days_before].presence&.to_i if body.key?(:reminder_days_before)
        attrs[:refund_window_hours] = body[:refund_window_hours].to_i if body.key?(:refund_window_hours)
        %i[price_display support_email welcome_line refund_policy refund_policy_note].each do |field|
          attrs[field] = body[field].to_s if body.key?(field)
        end
        profile.update!(attrs)
        render_one Api::Presenters.box_office(current_organization.reload)
      end
    end
  end
end
