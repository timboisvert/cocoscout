# frozen_string_literal: true

# The Scouting Report: "News for CocoScout Producers" (newsletters plan,
# step 5). CocoScout's own newsletter, written on Superadmin with the same
# composer and blocks as an organization's, and sent to the people who run
# organizations: one copy per person, written for one of their
# organizations (ScoutingReportAudience).
module ScoutingReport
  NAME = "The Scouting Report"
  TAGLINE = "News for CocoScout Producers"
  FROM_NAME = "The Scouting Report from CocoScout"
  REPLY_TO = "info@cocoscout.com"
  # The Notifications group its "a new issue is out" notice belongs to, and
  # the stream its copies are marked with.
  CATEGORY = "scouting_report"
  STREAM = "scouting-report"

  # Where a button can open a feature inside the reader's own organization:
  # key => [what the composer calls it, the path once the reader is in].
  # Every path is an organization-level page under /manage
  # (spec/services/scouting_report_spec.rb checks each against the routes).
  FEATURES = {
    "newsletters" => [ "Newsletters", "/manage/newsletters" ],
    "newsletter_settings" => [ "Newsletters settings", "/manage/newsletters/settings" ],
    "ticketing" => [ "Ticketing", "/manage/ticketing" ],
    "ticketing_settings" => [ "Ticketing settings", "/manage/ticketing/settings" ],
    "contracts" => [ "Contracts", "/manage/contracts" ],
    "courses" => [ "Courses", "/manage/courses" ],
    "shows" => [ "Shows", "/manage/shows" ],
    "productions" => [ "Productions", "/manage/productions" ],
    "money" => [ "Money", "/manage/money" ],
    "billing" => [ "Billing", "/manage/billing" ]
  }.freeze

  # What a paragraph "for one plan only" is matched against.
  PLAN_LABELS = { "producer" => "Producer", "pro" => "Pro" }.freeze

  POSTAL_ADDRESS_KEY = "scouting_report_postal_address"
  STOP_PURPOSE = :scouting_report_stop

  module_function

  # CocoScout's own mailing address, which every issue carries at its foot.
  # It is entered on Superadmin (The Scouting Report), and an issue can't be
  # sent until it is.
  def postal_address = SystemSetting.get(POSTAL_ADDRESS_KEY).to_s.strip.presence

  def postal_address=(value)
    SystemSetting.set(POSTAL_ADDRESS_KEY, value.to_s.gsub(/\s*\r?\n\s*/, ", ").squish.first(300))
  end

  # Coco for the masthead, as a picture a mail app can fetch.
  # Always a whole address: a mail app can't fetch "/assets/...". The host
  # is the caller's, else the one every email's links use.
  def coco_picture(**url_options)
    path = ActionController::Base.helpers.asset_path("cocoscout_email.png")
    return path if path.match?(%r{\A(?:https?:)?//})

    options = (ActionMailer::Base.default_url_options || {}).merge(url_options.compact).slice(:host, :protocol, :port)
    return path if options[:host].blank?

    Rails.application.routes.url_helpers.root_url(**options).chomp("/") + path
  end

  # The plan a reader's organization is on, in the two words a plan-only
  # paragraph uses: Pro for every organization with Pro (paid or given),
  # Producer for everyone else.
  def plan_for(organization)
    return nil unless organization

    organization.on_paid_plan? ? "pro" : "producer"
  end

  def plan_label(organization) = PLAN_LABELS[plan_for(organization)]

  # A feature inside the reader's own organization. The address asks them to
  # sign in if they aren't, switches them to that organization, and lands on
  # the feature (ScoutingReportsController#open). Takes the feature's key or
  # its path. With no organization (the web copy of an issue), it opens the
  # feature in whichever organization the reader is working in.
  def feature_url(feature, organization = nil, **url_options)
    key = feature_key(feature)
    return nil unless key

    Rails.application.routes.url_helpers.scouting_report_open_url(feature: key, o: organization&.id, **url_options)
  end

  def feature_key(feature)
    return feature.to_s if FEATURES.key?(feature.to_s)

    FEATURES.find { |_, (_, path)| path == feature.to_s }&.first
  end

  def feature_path(key) = FEATURES.dig(key.to_s, 1)

  # The link at the foot of every copy: a key for one person that never
  # expires, so an old issue's link still works.
  def stop_token(user) = user.signed_id(purpose: STOP_PURPOSE)

  def user_for_stop_token(token) = User.find_signed(token.to_s, purpose: STOP_PURPOSE)

  def stop_url(user, **url_options)
    Rails.application.routes.url_helpers.scouting_report_stop_url(token: stop_token(user), **url_options)
  end

  # An issue's page on cocoscout.com/scouting-report, once it has been sent.
  def issue_param(email) = [ email.id, email.subject.to_s.parameterize.first(80).presence ].compact.join("-")

  def issue_path(email) = Rails.application.routes.url_helpers.scouting_report_issue_path(issue: issue_param(email))

  def issues = FollowerEmail.scouting_reports.where(status: "sent").order(sent_at: :desc)

  # What a test must have been sent of: the words as they are now. Changing
  # who it goes to doesn't ask for another test.
  def draft_digest(email)
    Digest::SHA256.hexdigest([ email.subject.to_s, email.preheader.to_s, in_one_order(email.blocks).to_json ].join("\u0000"))
  end

  # The database keeps a block's fields in its own order, so the same words
  # are read in one order before they are compared.
  def in_one_order(value)
    case value
    when Hash then value.map { |key, inner| [ key.to_s, in_one_order(inner) ] }.sort_by(&:first).to_h
    when Array then value.map { |inner| in_one_order(inner) }
    else value
    end
  end

  def tested?(email) = email.targets["tested_digest"].present? && email.targets["tested_digest"] == draft_digest(email)
end
