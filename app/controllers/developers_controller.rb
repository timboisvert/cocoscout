# frozen_string_literal: true

# CocoScout for developers at cocoscout.com/developers (plan:
# ~/.claude/plans/cocoscout-api.md): open to everyone, signed in or not.
class DevelopersController < ApplicationController
  allow_unauthenticated_access
  layout "home"

  def index; end
  def mcp; end
  # /developers/reference/:topic: a getting-started topic or a resource.
  def reference
    @topic = params[:topic].presence || "introduction"
    # discount_codes, as the API spells it, finds discount-codes.
    return redirect_to(developers_reference_path(topic: @topic.tr("_", "-")), status: :moved_permanently) if @topic.include?("_")

    @resource = ApiReference.resource(@topic)
    raise ActionController::RoutingError, "No such topic" unless @resource || ApiReference.topic(@topic)
  end

  def guides; end

  def guide
    @guide = ApiReference::GUIDES.find { |g| g[:slug] == params[:slug] } || raise(ActionController::RoutingError, "No such guide")
  end
  def changelog; end

  def openapi
    render json: ApiReference.openapi
  end

  def llms
    render plain: ApiReference.llms_txt
  end
end
