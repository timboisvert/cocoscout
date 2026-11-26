# frozen_string_literal: true

# CocoScout for developers at cocoscout.com/developers (plan:
# ~/.claude/plans/cocoscout-api.md): open to everyone, signed in or not.
class DevelopersController < ApplicationController
  allow_unauthenticated_access
  layout "home"

  def index; end
  def mcp; end
  def reference; end
  def guides; end
  def guide; end
  def changelog; end

  def openapi
    render json: ApiReference.openapi
  end

  def llms
    render plain: ApiReference.llms_txt
  end
end
