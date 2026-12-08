# frozen_string_literal: true

# A form on an organization's own website that posts to CocoScout (Tim,
# 2026-12-07, replacing FormSubmit on the Stars & Garters booking page). Its
# fields are never set up here: the form's own <form action> points at
# #post_url, and whatever it sends is kept (WebsiteFormSubmission) and
# emailed to #recipients.
class WebsiteForm < ApplicationRecord
  MAX_RECIPIENTS = 10
  # A burst past this in a day is a spammer, not a booking rush; the rest are
  # turned away rather than emailed (email costs money per send).
  DAILY_LIMIT = 200

  belongs_to :organization
  belongs_to :created_by_user, class_name: "User", optional: true
  has_many :submissions, class_name: "WebsiteFormSubmission", dependent: :delete_all

  validates :name, presence: true, length: { maximum: 120 }
  validates :short_code, presence: true, uniqueness: true
  validate :recipients_are_addresses

  # cocoscout.com/f/K7M2P: a key from ShortKeyService, like /s/ and /c/.
  before_validation(on: :create) { self.short_code ||= ShortKeyService.generate(type: :form) }
  before_validation :normalize_website

  # "a@x.com, b@y.com" or an array, from the settings form.
  def recipients=(value)
    list = value.is_a?(String) ? value.split(/[\s,;]+/) : Array(value)
    super(list.map { |a| a.to_s.strip.downcase }.compact_blank.uniq)
  end

  def recipients_text = recipients.join(", ")

  def post_url
    Rails.application.routes.url_helpers.website_form_post_url(short_code, **default_url_options)
  end

  # Does a post that says it came from this page (its Origin or Referer)
  # belong to the form's website? A post that names no page is let in: only
  # a browser on another site is being turned away here, and a script can
  # leave the header off anyway.
  def accepts_from?(page)
    return true if website.blank? || page.blank?

    host = URI.parse(page.to_s).host.to_s.downcase.delete_prefix("www.")
    host.blank? || host == website || host.end_with?(".#{website}")
  rescue URI::InvalidURIError
    false
  end

  def over_daily_limit?
    submissions.where(created_at: 24.hours.ago..).count >= DAILY_LIMIT
  end

  def unhandled_count = submissions.where(handled_at: nil).count

  private

  def default_url_options
    Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
  end

  def normalize_website
    raw = website.to_s.strip.downcase
    if raw.blank?
      self.website = nil
      return
    end

    raw = "https://#{raw}" unless raw.match?(%r{\A[a-z][a-z0-9+.-]*://})
    host = (URI.parse(raw).host rescue nil)
    self.website = host.to_s.delete_prefix("www.").presence
    errors.add(:website, "isn't a web address") if website.nil?
  end

  def recipients_are_addresses
    errors.add(:recipients, "need at least one email address") if recipients.empty?
    errors.add(:recipients, "can be at most #{MAX_RECIPIENTS} addresses") if recipients.size > MAX_RECIPIENTS
    bad = recipients.reject { |a| a.match?(URI::MailTo::EMAIL_REGEXP) }
    errors.add(:recipients, "include #{bad.to_sentence}, which #{bad.one? ? "isn't an email address" : "aren't email addresses"}") if bad.any?
  end
end
