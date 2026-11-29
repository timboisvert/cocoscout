# frozen_string_literal: true

module PublicApi
  module V1
    class ProductsController < BaseController
      def index
        paginate(current_organization.ticket_products) { |p| Api::Presenters.product(p) }
      end
    end
  end
end
