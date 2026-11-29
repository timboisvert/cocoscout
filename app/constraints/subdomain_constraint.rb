# frozen_string_literal: true

# Routes for one subdomain: api.cocoscout.com, mcp.cocoscout.com (and
# api.localhost / api.example.com in development and tests).
class SubdomainConstraint
  def initialize(name)
    @prefix = "#{name}."
  end

  def matches?(request)
    request.host.to_s.start_with?(@prefix)
  end
end
