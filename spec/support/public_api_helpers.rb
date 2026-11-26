# frozen_string_literal: true

# Calling the API in request specs: api.example.com with a bearer key.
module PublicApiHelpers
  def api_key_for(organization, access: "read", mode: "live", user: nil)
    ApiKey.issue!(organization: organization, name: "Spec key", access: access, mode: mode, created_by: user || organization.owner)
  end

  def api_get(path, token:, params: {})
    host! "api.example.com"
    get path, params: params, headers: { "Authorization" => "Bearer #{token}" }
  end

  def api_post(path, token:, body: {}, headers: {}, method: :post)
    host! "api.example.com"
    public_send(method, path, params: body.to_json,
                              headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" }.merge(headers))
  end

  def json = JSON.parse(response.body)
end

RSpec.configure do |config|
  config.include PublicApiHelpers, type: :request
end
