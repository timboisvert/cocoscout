# frozen_string_literal: true

# The Scouting Report, CocoScout's own newsletter (newsletters plan, step
# 5), drawn with the same blocks and layout as an organization's email to
# its followers (EmailBlockViews, layouts/follower_mailer) and fitted to the
# reader: their first name, their organization's name and numbers
# (ScoutingReportNumbers), the paragraphs for their plan, and buttons that
# open a feature inside their own organization.
#
# It goes out on the newsletters' own Mailgun domain with that domain's key,
# as FollowerMailer does, marked as its own stream. Its copies are counted
# in what CocoScout sends (MailVolume) and against no organization.
class ScoutingReportMailer < ApplicationMailer
  include EmailBlockViews

  skip_before_action :attach_logo
  layout "follower_mailer"

  # One reader's copy: a FollowerEmailDelivery with a user and the
  # organization it was written for.
  def issue(delivery)
    @delivery = delivery
    @follower_email = delivery.follower_email
    user = delivery.user
    @unsubscribe_url = ScoutingReport.stop_url(user, **default_url_options)
    headers["List-Unsubscribe"] = "<#{@unsubscribe_url}>"
    headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
    message.mailgun_variables = { "delivery_id" => delivery.id.to_s } if message.respond_to?(:mailgun_variables=)
    compose(to: delivery.email, organization: delivery.organization, first_name: first_name_of(user))
  end

  # A test, to a superadmin or anyone they name: the draft as it is now,
  # written as one organization's owner would get it (or as a reader with
  # no organization chosen), with a line saying it's a test.
  def test_email(follower_email, to:, organization: nil, note: nil)
    @follower_email = follower_email
    reader = organization ? "the owner of #{organization.name} (#{ScoutingReport.plan_label(organization)})" : "a reader with no organization chosen"
    @test_note = ScoutingReportTemplates.render("scouting_report_test_note", subject: follower_email.subject, reader: reader)[:body]
    @test_words = note.to_s.strip.presence
    @unsubscribe_url = nil
    compose(to: to, organization: organization, first_name: first_name_of(organization&.owner), subject_prefix: "[Test] ")
  end

  # The issue as a reader gets it, for the composer's preview: as a reader
  # with no organization chosen, or as the owner of one. `dark` draws it
  # roughly as a mail app in dark mode does.
  def preview(follower_email, organization: nil, first_name: nil, dark: false)
    @follower_email = follower_email
    @dark = dark
    @unsubscribe_url = "#stop"
    compose(to: "preview@cocoscout.com", organization: organization, first_name: organization ? first_name_of(organization.owner) : first_name)
  end

  # A sent issue's blocks as HTML for its page on cocoscout.com
  # (/scouting-report): no reader, so the fallback words read, the
  # plan-only blocks are left out, and nothing is counted.
  def self.web_html(follower_email)
    new.send(:web_fragment, follower_email)
  end

  private

  def web_fragment(follower_email)
    @follower_email = follower_email
    prepare(organization: nil, first_name: nil)
    render_to_string("follower_mailer/follower_email", layout: false)
  end

  def prepare(organization:, first_name:)
    # The layout draws The Scouting Report's own top and foot when there is
    # no sending organization.
    @organization = nil
    @reader_organization = organization
    @reader_plan = ScoutingReport.plan_for(organization)
    @accent = EmailButton::PINK
    @font_stack = Organization::EMAIL_FONTS.fetch("clean").last
    @button_shape = "rounded"
    @fill = ScoutingReportNumbers.for(organization, first_name: first_name)
    @blocks = block_views(@follower_email)
    @footer_words = if organization
      ScoutingReportTemplates.render("scouting_report_footer", organization_name: organization.name)[:body]
    else
      ScoutingReportTemplates.render("scouting_report_footer_web")[:body]
    end
    @preheader = fill_text(@follower_email.preheader)
  end

  def compose(to:, organization:, first_name:, subject_prefix: "")
    prepare(organization: organization, first_name: first_name)
    headers["X-CocoScout-Stream"] = ScoutingReport::STREAM
    domain = ENV["FOLLOWERS_MAIL_DOMAIN"].presence
    sender = domain ? "news@#{domain}" : "info@cocoscout.com"
    options = {
      to: to,
      from: %("#{ScoutingReport::FROM_NAME}" <#{sender}>),
      reply_to: ScoutingReport::REPLY_TO,
      subject: "#{subject_prefix}#{fill_text(@follower_email.subject)}"
    }
    options[:domain] = domain if domain
    # The newsletters' domain sends with its own Mailgun key (see
    # FollowerMailer#compose). It goes to the delivery method, never onto
    # the message, where the mail interceptors and the email log would read it.
    key = ENV["FOLLOWERS_MAILGUN_API_KEY"].presence
    options[:delivery_method_options] = { api_key: key } if domain && key
    html = render_to_string("follower_mailer/follower_email", layout: "follower_mailer")
    # A real copy counts its opens and clicks. A test and a preview don't.
    html = FollowerEmailTracking.apply(html, @delivery, url_options: default_url_options) if @delivery
    mail(options) do |format|
      format.text { render plain: NewsletterPlainText.from(@blocks, footer: plain_footer) }
      format.html { render html: html.html_safe, layout: false }
    end
  end

  def first_name_of(user) = user&.person&.name.to_s.split.first.to_s

  # The Scouting Report has no ticket pages of its own to mark; EmailBlockViews asks.
  def tag_links(html) = html
  def with_campaign(url) = url.to_s

  def plain_footer
    [ helpers.strip_tags(@footer_words.to_s).squish, ScoutingReport.postal_address,
      (@unsubscribe_url && @unsubscribe_url != "#stop" ? "Stop getting The Scouting Report: #{@unsubscribe_url}" : nil),
      "CocoScout: https://www.cocoscout.com" ].compact
  end
end
