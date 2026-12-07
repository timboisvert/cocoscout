# frozen_string_literal: true

# The templates that come with CocoScout (the Newsletters redesign, page
# 22): the six ways an email could start before templates, as starters.
# They are defined here, the same for every organization, and nobody can
# change them. "Make it yours" copies one into the organization's own
# templates (NewsletterTemplate.from_starter!), where it can be changed.
#
# A starter's words come from the seeded FollowerTemplates. Its fill-ins
# about a date ({{show_title}}, {{show_date}}, {{show_time}}) and {{month}}
# stay in the words, and are written in when an email is started from it
# (NewsletterTemplateFill).
module NewsletterStarters
  # A starter, read the way an organization's own template is.
  class Starter
    include NewsletterTemplateParts

    attr_reader :key, :name, :line, :subject, :preheader, :blocks, :settings

    def initialize(key:, name:, line:, subject:, blocks:, settings: {})
      @key = key
      @name = name
      @line = line
      @subject = subject
      @preheader = nil
      @blocks = blocks
      @settings = settings
    end

    def starter? = true
    def to_param = key
  end

  # key => [name, the line under it, the FollowerTemplates key of its words]
  STARTERS = {
    "one_show" => [ "One show", "Its poster, the date, and a tickets button.", "follower_start_announce" ],
    "last_chance" => [ "Last chance", "A date that is close, with the seats it has left.", "follower_start_last_chance" ],
    "just_added" => [ "Just added", "A date that has just gone on sale.", "follower_start_just_added" ],
    "thank_you" => [ "Thank you for coming", "To the people who bought tickets, with what is coming next.", "follower_start_thank_you" ],
    "plain_letter" => [ "A plain letter", "Your words, and nothing else to start.", "follower_start_plain" ],
    "monthly_lineup" => [ "Monthly lineup", "Everything coming up in the next 30 days, under the month's name.", "follower_start_monthly_lineup" ]
  }.freeze

  # The starting points an email had before templates (FollowerEmailStarts),
  # and the starter each became.
  FROM_START = { "announce" => "one_show", "last_chance" => "last_chance", "just_added" => "just_added",
                 "thank_you" => "thank_you", "plain" => "plain_letter", "this_month" => "monthly_lineup" }.freeze

  # The starters every organization is given as templates of its own the
  # first time it opens Templates (NewsletterTemplate.made_for!).
  MADE_FOR_EVERYONE = %w[monthly_lineup].freeze

  module_function

  def keys = STARTERS.keys
  def key?(key) = STARTERS.key?(key.to_s)

  def all(organization)
    keys.map { |key| find(organization, key) }
  end

  def find(organization, key)
    key = key.to_s
    name, line, words_key = STARTERS.fetch(key) { return nil }
    words = FollowerTemplates.render(words_key, first_name: "{{first_name}}", organization_name: organization.name, month: "{{month}}",
                                                show_title: "{{show_title}}", show_date: "{{show_date}}", show_time: "{{show_time}}")
    subject = CGI.unescapeHTML(words[:subject].to_s).strip
    Starter.new(key: key, name: name, line: line, subject: subject, settings: settings_for(key),
                blocks: blocks_for(organization, key, words[:body].to_s))
  end

  def settings_for(key)
    # "Thank you for coming" is about a date that has happened, and goes to
    # the people who bought tickets to it.
    key == "thank_you" ? { "wants" => "recent", "audience" => "bought" } : {}
  end

  def blocks_for(organization, key, body)
    case key
    when "one_show", "just_added"
      [ block("text", "html" => body), block("show", "show_id" => nil, "words" => "", "pick" => "upcoming") ]
    when "last_chance"
      # The seats left are one of the parts a show block can draw.
      [ block("text", "html" => body), block("show", "show_id" => nil, "words" => "", "pick" => "upcoming", "parts" => %w[tagline description seats]) ]
    when "thank_you"
      [ block("text", "html" => body),
        block("shows", "heading" => "Coming up next", "mode" => "pick", "show_ids" => [], "days" => 30, "layout" => "list",
                       "rule" => EmailShowsRule::DEFAULT.merge("days" => 60)) ]
    when "monthly_lineup"
      heading = CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(body)).squish
      [ block("heading", "text" => heading),
        block("text", "html" => "", "spot" => true),
        block("shows", "heading" => "", "mode" => "pick", "show_ids" => [], "days" => 30, "layout" => "three",
                       "rule" => EmailShowsRule::DEFAULT.merge("skip_sold_out" => true, "skip_not_on_sale" => true)),
        everything_button(organization) ].compact
    else
      [ block("text", "html" => body) ]
    end
  end

  # "See everything coming up", to the organization's ticket page when it
  # has one.
  def everything_button(organization)
    url = ticket_page_url(organization)
    url && block("button", "label" => "See everything coming up", "url" => url)
  end

  def ticket_page_url(organization)
    profile = TicketingProfile.find_by(organization: organization)
    return nil unless profile&.slug.present? && (profile.enabled? || (profile.contract_dates && ContractTicketPage.page?(organization)))

    Rails.application.routes.url_helpers.tickets_box_office_url(org: profile.slug, **ActionMailer::Base.default_url_options)
  end

  def block(type, fields) = EmailBlocks.blank(type).merge(fields)
end
