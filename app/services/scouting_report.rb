# frozen_string_literal: true

# The Scouting Report: "News for CocoScout Producers" (newsletters plan,
# step 5). CocoScout's own newsletter, written on Superadmin with the same
# composer and blocks as an organization's, and sent to the people who run
# organizations.
module ScoutingReport
  NAME = "The Scouting Report"
  TAGLINE = "News for CocoScout Producers"

  # Where a button can open a feature inside the reader's own organization:
  # key => [what the composer calls it, the path once the reader is in].
  FEATURES = {
    "newsletters" => [ "Newsletters", "/manage/newsletters" ],
    "newsletter_settings" => [ "Newsletters settings", "/manage/newsletters/settings" ],
    "ticketing" => [ "Ticketing", "/manage/ticketing" ],
    "contracts" => [ "Contracts", "/manage/contracts" ],
    "billing" => [ "Billing", "/manage/billing" ],
    "productions" => [ "Productions", "/manage/productions" ],
    "money" => [ "Money", "/manage/money" ]
  }.freeze

  POSTAL_ADDRESS_KEY = "scouting_report_postal_address"

  module_function

  # CocoScout's own mailing address, which every issue carries at its foot.
  # It is entered on Superadmin (The Scouting Report), and an issue can't be
  # sent until it is.
  def postal_address = SystemSetting.get(POSTAL_ADDRESS_KEY).to_s.strip.presence

  # Coco for the masthead, as a picture a mail app can fetch.
  def coco_url(**url_options)
    ActionController::Base.helpers.asset_url("cocoscout_email.png", **url_options.slice(:host, :protocol, :port))
  end

  # A feature inside the reader's own organization: the address switches
  # them to that organization on the way (the same link notifications use).
  # A reader with no organization lands on the feature's own address.
  def feature_url(path, organization, **url_options)
    routes = Rails.application.routes.url_helpers
    base = routes.root_url(**url_options).chomp("/")
    return "#{base}#{path}" unless organization

    "#{base}#{path}#{path.include?('?') ? '&' : '?'}organization_id=#{organization.id}"
  end
end
