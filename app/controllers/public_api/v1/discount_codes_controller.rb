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
    end
  end
end
