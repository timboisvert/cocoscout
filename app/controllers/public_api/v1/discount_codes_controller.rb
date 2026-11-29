# frozen_string_literal: true

module PublicApi
  module V1
    class DiscountCodesController < BaseController
      def index
        scope = current_organization.ticket_discount_codes.includes(:ticket_listing)
        scope = scope.where(active: params[:active].to_s == "true") if params[:active].present?
        paginate(scope) { |code| Api::Presenters.discount_code(code) }
      end

      def show
        render_one Api::Presenters.discount_code(current_organization.ticket_discount_codes.find(params[:id]))
      end

      # POST /v1/discount_codes
      # { code, kind: "fixed"|"percent", amount_cents | percent, show_id | production_id, ticket_type_ids, max_uses, min_tickets, starts_at, ends_at }
      def create
        code = current_organization.ticket_discount_codes.new(shared_with: "nobody", active: true)
        assign(code)
        code.save!
        render_one Api::Presenters.discount_code(code), status: :created
      end

      def update
        code = current_organization.ticket_discount_codes.find(params[:id])
        assign(code)
        code.save!
        render_one Api::Presenters.discount_code(code)
      end

      # A code nobody used is deleted; a used one is turned off, so its orders keep it.
      def destroy
        code = current_organization.ticket_discount_codes.find(params[:id])
        if code.uses_count.zero?
          code.destroy!
          render_one({ id: code.id, deleted: true })
        else
          code.update!(active: false)
          render_one Api::Presenters.discount_code(code).merge(deleted: false)
        end
      end

      private

      def assign(code)
        attrs = {}
        attrs[:code] = body[:code] if body.key?(:code)
        attrs[:kind] = body[:kind] if body.key?(:kind)
        attrs[:amount_cents] = body[:amount_cents] if body.key?(:amount_cents)
        attrs[:percent] = body[:percent] if body.key?(:percent)
        %i[max_uses min_tickets active].each { |k| attrs[k] = body[k] if body.key?(k) }
        attrs[:starts_at] = time_param_from(body[:starts_at]) if body.key?(:starts_at)
        attrs[:ends_at] = time_param_from(body[:ends_at]) if body.key?(:ends_at)
        if body.key?(:show_id)
          show = Show.where(production_id: current_organization.productions.select(:id)).find(body[:show_id])
          attrs[:ticket_listing] = show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets."))
          attrs[:production] = nil
        elsif body.key?(:production_id)
          attrs[:production] = current_organization.productions.find(body[:production_id])
          attrs[:ticket_listing] = nil
        end
        if body.key?(:ticket_type_ids)
          ids = Array(body[:ticket_type_ids]).map(&:to_i)
          known = TicketTier.joins(:ticket_listing).where(ticket_listings: { organization_id: current_organization.id }, id: ids).pluck(:id)
          raise Error.new("bad_parameter", "ticket_type_ids include types that aren't yours.", status: :bad_request) if (ids - known).any?

          attrs[:ticket_tier_ids] = ids
        end
        code.assign_attributes(attrs)
      end

      def time_param_from(raw)
        return nil if raw.blank?

        Time.zone.parse(raw.to_s) || raise(ArgumentError)
      rescue ArgumentError
        raise Error.new("bad_parameter", "Dates must look like 2026-12-01 or 2026-12-01T20:00:00-06:00.", status: :bad_request)
      end
    end
  end
end
