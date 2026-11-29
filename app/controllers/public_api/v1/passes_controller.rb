# frozen_string_literal: true

module PublicApi
  module V1
    class PassesController < BaseController
      def index
        scope = current_organization.ticket_passes
        scope = scope.where(status: params[:status]) if params[:status].present?
        paginate(scope) { |p| Api::Presenters.pass(p) }
      end

      def show
        render_one Api::Presenters.pass(current_organization.ticket_passes.find(params[:id]))
      end
    end
  end
end
