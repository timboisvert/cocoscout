# frozen_string_literal: true

# One time someone sent a website form (WebsiteForm): every field it sent,
# as [name, value] pairs in the order they came, so a field added to the form
# on the website shows up here with nothing set up in CocoScout.
#
# Fields whose names start with an underscore are instructions, not answers,
# and are never kept. They follow FormSubmit's names, so a form moved over
# from FormSubmit keeps working with only its action changed:
#   _subject  the email's subject line
#   _next     where the browser goes after sending
#   _replyto  the address replies go to (else a field named email)
#   _honey    a hidden field people never fill in; when it is filled in, the
#             post is a bot's and is dropped (_gotcha works too)
# Others (_captcha, _template, _cc, _autoresponse) are ignored.
class WebsiteFormSubmission < ApplicationRecord
  MAX_FIELDS = 100
  MAX_VALUE = 10_000
  HONEYPOTS = %w[_honey _gotcha].freeze
  # What browsers and form tools add on their own; never an answer.
  NOT_ANSWERS = %w[authenticity_token utf8 g-recaptcha-response h-captcha-response cf-turnstile-response].freeze

  belongs_to :website_form
  belongs_to :organization

  scope :recent, -> { order(created_at: :desc) }
  scope :unhandled, -> { where(handled_at: nil) }

  # The answers in a post's body (request.request_parameters), without the
  # form's instructions.
  def self.fields_from(params)
    params.to_h.filter_map do |name, value|
      next if name.to_s.start_with?("_") || NOT_ANSWERS.include?(name.to_s)

      text = case value
      when Array then value.flatten.map(&:to_s).compact_blank.join(", ")
      when Hash then value.map { |k, v| "#{k}: #{v}" }.join(", ")
      when ActionDispatch::Http::UploadedFile then nil
      else value.to_s
      end
      next if text.nil?

      [ name.to_s.first(200), text.first(MAX_VALUE) ]
    end.first(MAX_FIELDS)
  end

  # Is this post a bot's? Its honeypot field has something in it.
  def self.bot?(params)
    HONEYPOTS.any? { |name| params[name].present? }
  end

  # Who replies go to: the form's _replyto, else the first field named like
  # email, when it holds an address.
  def self.reply_address(params, fields)
    candidates = [ params["_replyto"] ] + fields.select { |name, _| name.to_s.downcase.delete("-_ ").in?(%w[email emailaddress youremail]) }.map(&:last)
    candidates.map { |a| a.to_s.strip }.find { |a| a.match?(URI::MailTo::EMAIL_REGEXP) }
  end

  # "inquiry_type" reads "Inquiry type".
  def self.label(name)
    name.to_s.tr("_-", "  ").squish.humanize.presence || name.to_s
  end

  def handled? = handled_at.present?

  # The value of the first field with this name.
  def value(name) = fields.find { |n, _| n == name }&.last

  # What a list row calls it: a name field if there is one, else the email.
  def from_label
    named = fields.find { |n, v| n.to_s.downcase.delete("-_ ").in?(%w[name fullname yourname]) && v.present? }&.last
    first_last = [ value("first_name"), value("last_name") ].compact_blank.join(" ").presence
    named || first_last || email || "Someone"
  end

  # The longest answer, cut short, for a list row.
  def preview
    fields.map(&:last).reject { |v| v == email || v == from_label }.max_by { |v| v.to_s.length }.to_s.squish.truncate(140)
  end
end
