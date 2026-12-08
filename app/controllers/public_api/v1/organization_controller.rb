# frozen_string_literal: true

module PublicApi
  module V1
    class OrganizationController < BaseController
      skip_before_action :authenticate_key!, :require_pro!, only: %i[home not_found]
      skip_before_action :require_write!, only: :not_found
      skip_around_action :in_organization_time_zone, :idempotently, :dry_run_for_test_keys, only: %i[home not_found]

      # GET /v1/organization
      def show
        render_one Api::Presenters.organization(current_organization).merge(
          key: { name: current_key.name, access: current_key.access, mode: current_key.mode }
        )
      end

      # GET / on api.cocoscout.com
      def home
        render json: { name: "CocoScout API", version: "v1", reference: "https://cocoscout.com/developers/reference" }
      end

      def not_found
        render_error(Error.new("no_such_endpoint", "There's no #{request.method} #{request.path} in the CocoScout API. The reference is at https://cocoscout.com/developers/reference.",
                               status: :not_found))
      end
    end
  end
end
