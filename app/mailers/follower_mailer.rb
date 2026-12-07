# frozen_string_literal: true

# Email to followers (Newsletters), in the organization's own look: its logo
# or banner, color, font, and button shape at the top, the email's blocks
# (EmailBlocks, drawn by EmailBlockViews), and a footer with why they got it,
# the postal address, and an unsubscribe link. Sent on its own Mailgun domain
# when there is one (FOLLOWERS_MAIL_DOMAIN, news.cocoscout.com) so a bad
# list can never hurt sign-in or payment mail on cocoscout.com. CocoScout's
# own notes about lists (a share, an export) are FollowerNoticeMailer.
class FollowerMailer < ApplicationMailer
  include TicketingHelper
  include EmailBlockViews

  skip_before_action :attach_logo
  layout "follower_mailer"

  def follower_email(delivery)
    @delivery = delivery
    @follower = delivery.follower
    @follower_email = delivery.follower_email
    @organization = @follower_email.organization
    @unsubscribe_url = follower_unsubscribe_url(token: @follower.unsubscribe_token, **default_url_options)
    headers["List-Unsubscribe"] = "<#{@unsubscribe_url}>"
    headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
    message.mailgun_variables = { "delivery_id" => delivery.id.to_s } if message.respond_to?(:mailgun_variables=)
    compose(to: @follower.email, first_name: @follower.first_name)
  end

  # A copy to the manager or anyone they name, with a line saying it's a
  # test, and their note when they wrote one.
  def test_email(follower_email, user, to: nil, note: nil)
    @follower_email = follower_email
    @organization = follower_email.organization
    @test_note = FollowerTemplates.render("follower_email_test_note", subject: follower_email.subject)[:body]
    @test_words = note.to_s.strip.presence
    @unsubscribe_url = nil
    compose(to: to.presence || user.email_address, first_name: user.person&.name.to_s.split.first, subject_prefix: "[Test] ")
  end

  # The email as a follower would get it, for the composer's preview: as
  # the manager, or as a follower they chose. `dark` draws it roughly as a
  # mail app in dark mode does.
  def preview(follower_email, first_name, follower: nil, dark: false)
    @follower_email = follower_email
    @organization = follower_email.organization
    @follower = follower
    @dark = dark
    @unsubscribe_url = "#unsubscribe"
    compose(to: "preview@cocoscout.com", first_name: follower ? follower.first_name : first_name)
  end

  # The email as the editor draws it, to be written on (Design A): the same
  # layout and the same block templates as a reader's copy, with each block
  # in a wrapper that names it, every block kept (EmailBlockViews), and
  # fill-ins left as typed. Nothing here is ever sent.
  def canvas(follower_email)
    @follower_email = follower_email
    @organization = follower_email.organization
    @canvas = true
    @unsubscribe_url = "#unsubscribe"
    compose(to: "preview@cocoscout.com", first_name: "")
  end

  private

  def compose(to:, first_name:, subject_prefix: "")
    @accent = @organization.email_accent
    @font_stack = @organization.email_font_stack
    @button_shape = @organization.email_button_shape_key
    @fill = { "first_name" => first_name.to_s, "organization_name" => @organization.name }
    @blocks = block_views(@follower_email)
    @footer_words = why_words
    @ticket_page = ticket_page
    @preheader = fill_text(@follower_email.preheader)
    headers["X-CocoScout-Stream"] = "followers"
    domain = ENV["FOLLOWERS_MAIL_DOMAIN"].presence
    sender = domain ? "news@#{domain}" : "info@cocoscout.com"
    options = {
      to: to,
      from: %("#{@organization.name.delete('"')} via CocoScout" <#{sender}>),
      subject: "#{subject_prefix}#{fill_text(@follower_email.subject)}"
    }
    reply_to = @organization.newsletter_reply_address
    options[:reply_to] = reply_to if reply_to
    options[:domain] = domain if domain
    # A Mailgun sending key belongs to one domain, and the app's own is
    # cocoscout.com's (it is refused for any other), so the followers' domain
    # sends with its own key. It goes to the delivery method, never onto the
    # message, where the mail interceptors and the email log would read it.
    key = ENV["FOLLOWERS_MAILGUN_API_KEY"].presence
    options[:delivery_method_options] = { api_key: key } if domain && key
    html = render_to_string("follower_mailer/follower_email", layout: "follower_mailer")
    # A real copy counts its opens and clicks (FollowerEmailTracking). A
    # test and a preview are left as written.
    html = FollowerEmailTracking.apply(html, @delivery, url_options: default_url_options) if @delivery
    mail(options) do |format|
      format.text { render plain: (@canvas ? "" : NewsletterPlainText.from(@blocks, footer: plain_footer)) }
      format.html { render html: html.html_safe, layout: false }
    end
  end

  # Links to this organization's ticket pages carry the email's campaign, so
  # a ticket bought from it counts on the email's page.
  def tag_links(html)
    html.gsub(%r{href="([^"]*/tickets/[^"]*)"}) { %(href="#{ERB::Util.html_escape(with_campaign(CGI.unescapeHTML(Regexp.last_match(1))))}") }
  end

  def with_campaign(url)
    uri = URI.parse(url)
    query = Rack::Utils.parse_query(uri.query.to_s).merge("utm_source" => "cocoscout", "utm_medium" => "email",
                                                          "utm_campaign" => @follower_email.campaign_key)
    uri.query = query.to_query
    uri.to_s
  rescue URI::InvalidURIError
    url
  end

  # Why this follower gets it, in one line, from how they joined
  # (FollowerSource): at a checkout (naming the organization that sold), on a
  # course's sign-up page, from the ticket page, or added by the
  # organization. A test or a preview has no follower and says the plain one.
  def why_words
    source = @follower && FollowerEmailWhy.source(@follower)
    key, extra = FollowerEmailWhy.template(source)
    FollowerTemplates.render(key, { organization_name: @organization.name }.merge(extra))[:body]
  end

  # The organization's ticket page, at the foot of every email from one that
  # has a box office or a page for its contracted dates: [words, url].
  def ticket_page
    profile = TicketingProfile.find_by(organization: @organization)
    return nil unless profile && (profile.enabled? || (profile.contract_dates && ContractTicketPage.page?(@organization)))

    # The words are the short link, the one we want shared; the link itself
    # is the page's own address, so the campaign rides along and the sale is
    # counted as coming from this email.
    url = tickets_box_office_url(org: profile.slug, **default_url_options)
    short = short_link_url(code: ShortLink.canonical_for!(profile).code, **default_url_options)
    [ short.sub(%r{\Ahttps?://(www\.)?}, ""), with_campaign(url) ]
  end

  # The foot of the plain-text version.
  def plain_footer
    [ @organization.email_footer_line.presence, helpers.strip_tags(@footer_words.to_s).squish, @organization.email_postal_address.presence,
      (@unsubscribe_url && @unsubscribe_url != "#unsubscribe" ? "Unsubscribe: #{@unsubscribe_url}" : nil), "Sent with CocoScout" ].compact
  end

  # A date's row. Its button follows the date to whoever sells it: this
  # organization's own box office, the organization that sells it under a
  # contract (marked as coming from this email, so the sale is counted), or
  # a link to another site, whose sales can't be counted.
  def show_block(show)
    production = show.production
    sold = FollowerEmailTickets.for(show, @organization)
    url = sold&.cocoscout? ? with_campaign(tickets_event_url(org: sold.profile.slug, event: sold.listing.slug, **default_url_options)) : sold&.url
    poster = show.safe_poster_variant(:small) || production.safe_poster_variant(:small)
    # Read as this copy is drawn, so a date that sold out since the email
    # was written says so on its button.
    facts = EmailShowFacts.for(show, @organization, sold: sold, cached: true)
    {
      title: show.secondary_name.presence || production.name,
      when: show.date_and_time.strftime("%a, %b %-d · %-l:%M %p"),
      place: show.venue_location&.name,
      url: url,
      facts: facts,
      sold_out: facts.sold_out?,
      button: if facts.sold_out? then "Sold out" elsif sold&.cocoscout? then "Buy tickets" else "Get tickets" end,
      seller_line: (sold.seller && sold.cocoscout? ? "Tickets from #{sold.seller.name}" : nil if sold),
      poster_url: poster ? Rails.application.routes.url_helpers.rails_representation_url(poster, **default_url_options) : nil,
      initials: production.respond_to?(:initials) ? production.initials : production.name.to_s.first(2).upcase
    }
  end
end
