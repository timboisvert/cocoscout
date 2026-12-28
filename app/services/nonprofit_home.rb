# frozen_string_literal: true

# Home for a nonprofit (1.6): the row of donations between Actions and the
# week, and the Actions lines for what a nonprofit has due (January's
# year-end letters, a sales tax certificate about to end). An organization
# that answered No has none of it, and neither does a nonprofit that has
# never had a donation or a campaign (a section shows by use).
#
#   home = NonprofitHome.new(organization)
#   home.row?        # the three cards
#   home.actions     # [{ key:, topic:, tone:, text:, action: }, ...]
class NonprofitHome
  # Year-end letters are an Actions line from January 1 through March.
  LETTERS_UNTIL_MONTH = 3

  attr_reader :organization

  def initialize(organization, today: Date.current)
    @organization = organization
    @status = organization.nonprofit_status
    @today = today
  end

  def nonprofit? = @status.nonprofit?

  def row? = nonprofit? && (campaign.present? || organization.ticket_donations.was_given.exists?)

  # The campaign that is running: the one started last.
  def campaign
    return @campaign if defined?(@campaign)

    @campaign = nonprofit? ? organization.donation_campaigns.not_ended.newest.detect(&:taking_donations?) : nil
  end

  def month_start = @today.beginning_of_month
  def month = @month ||= given(month_start)
  def year_range = @year_range ||= @status.year_containing(@today)
  def year = @year ||= given(year_range.begin)
  def funds_count = @funds_count ||= organization.funds.where(archived_at: nil).count

  # "This year", or "This year, since July 1" when the year isn't the calendar's.
  def year_title = @status.calendar_year? ? "This year" : "This year, since #{year_range.begin.strftime('%B %-d')}"

  def year_words
    [ "donations and grants", (funds_count.positive? ? "#{funds_count} #{'fund'.pluralize(funds_count)}" : nil) ].compact.join(" · ")
  end

  # The Actions lines. letters: for whoever reads Donations; certificate:
  # for the owner and managers.
  def actions(donations: true, certificate: true)
    return [] unless nonprofit?

    [ (letters_line if donations), (certificate_line if certificate) ].compact
  end

  private

  Sum = Data.define(:count, :cents)

  def given(from)
    count, cents = organization.ticket_donations.given.where(paid_at: from.beginning_of_day..).pick(Arel.sql("COUNT(*)"), Arel.sql("COALESCE(SUM(total_cents), 0)"))
    Sum.new(count.to_i, cents.to_i)
  end

  def helpers = ActiveSupport::NumberHelper
  def routes = Rails.application.routes.url_helpers

  def letters_line
    return unless @today.month <= LETTERS_UNTIL_MONTH

    donors = DonorYear.new(organization, @today.year - 1)
    unsent = donors.unsent
    return if unsent.empty?

    # Tinted, as drawn (the box tints its :red lines pink).
    { key: "year-end-letters", topic: "Donations", tone: :red,
      text: "Year-end letters for #{@today.year - 1} are ready to review: #{unsent.size} #{'letter'.pluralize(unsent.size)}, #{helpers.number_to_currency(unsent.sum(&:total_cents) / 100.0)}",
      action: { path: routes.manage_donation_letters_path(year: @today.year - 1) } }
  end

  def certificate_line
    certificate = @status.certificate
    return unless certificate&.expires_on && certificate.expires_on <= @today + NonprofitCertificateReminderJob::DAYS_AHEAD

    words = certificate.expires_on < @today ? "ended on #{certificate.expires_on.strftime('%B %-d, %Y')}" : "is good until #{certificate.expires_on.strftime('%B %-d, %Y')}"
    { key: "sales-tax-certificate", topic: "Money", tone: :amber,
      text: "Your #{certificate.state_name} sales tax certificate #{words}",
      action: { path: routes.section_manage_organization_path(organization, section: "nonprofit") } }
  end
end
