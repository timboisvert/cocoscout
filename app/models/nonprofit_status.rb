# frozen_string_literal: true

# Whether an organization is a nonprofit, and everything that goes with the
# answer (Tim, 2026-12-26: "What if we declared organizationally that we're
# a non-profit ... Store all the relevant info about their status and needs
# at a very high level ... change all the downstream things").
#
# This is the one reader. The answer is stated once, at first setup or in
# Organization settings → Nonprofit, by the owner or a manager, and every
# part of CocoScout requests it here: Books' wording, the sentence on a
# donation's receipt, the Form 990 summary, the sales tax certificate, the
# roles on offer, Home. Nothing else asks the question or keeps a copy
# (spec/models/nonprofit_status_spec.rb fails on another nonprofit flag).
#
# The price never reads it: Pro costs the same for everyone.
class NonprofitStatus
  Kind = Struct.new(:key, :title, :line, keyword_init: true)
  KINDS = [
    Kind.new(key: "c3", title: "A 501(c)(3)", line: "With its own letter from the IRS. Donations are tax-deductible."),
    Kind.new(key: "exempt_body", title: "A church, school, or government body", line: "Exempt without an IRS letter. Donations are tax-deductible."),
    Kind.new(key: "sponsored", title: "Under a fiscal sponsor", line: "Another nonprofit receives donations for us."),
    Kind.new(key: "other", title: "Another kind of nonprofit", line: "A club or an association. Donations are not tax-deductible.")
  ].freeze
  # Receipts may say a donation is tax-deductible. A sponsored organization's
  # donations belong to its sponsor, so its own receipts never say so.
  DEDUCTIBLE = %w[c3 exempt_body].freeze
  # It files a Form 990 of its own. A church, a public school, and a
  # government body don't; a sponsored organization is on its sponsor's.
  FILES_990 = %w[c3 other].freeze
  # Statement wording when no goods or services came with the donation.
  NOTHING_RECEIVED = "No goods or services were provided in exchange for this donation."

  Certificate = Struct.new(:state, :number, :expires_on, :file, keyword_init: true) do
    def state_name = UsStates::NAMES[state]
    def expired?(on = Date.current) = expires_on.present? && expires_on < on
    # "Florida, number 85-8012345678C-9, good until March 31, 2029"
    def words
      [ state_name, ("number #{number}" if number.present?), ("good until #{expires_on.strftime('%B %-d, %Y')}" if expires_on) ].compact.join(", ")
    end
  end

  attr_reader :organization

  def self.for(organization) = organization.nonprofit_status

  def initialize(organization)
    @organization = organization
  end

  def nonprofit? = organization.nonprofit
  def profile = organization.nonprofit_profile
  def tax_setting = organization.tax_setting

  # --- The kind, and what it decides --------------------------------------

  def kind = (profile&.kind if nonprofit?)
  def kind_title = KINDS.find { |kind| kind.key == self.kind }&.title
  def deductible? = kind.in?(DEDUCTIBLE)
  def files_990? = nonprofit? && (kind.nil? || kind.in?(FILES_990))

  # "a 501(c)(3)", for a sentence: "Riverside Players, Inc. is a 501(c)(3)".
  def kind_words
    case kind
    when "c3" then "a 501(c)(3)"
    when "exempt_body" then "a tax-exempt organization"
    when "sponsored" then "a nonprofit under a fiscal sponsor"
    else "a nonprofit"
    end
  end

  # --- Its name and number --------------------------------------------------

  def legal_name = tax_setting&.legal_name.presence || organization.name
  def ein = tax_setting&.ein.presence
  # "36-4471902". An EIN is printed in full on every receipt, so it is shown
  # in full to the people who entered it.
  def ein_words = ein && "#{ein[0, 2]}-#{ein[2..]}"
  def state = tax_setting&.state.presence
  def state_name = UsStates::NAMES[state]
  def irs_confirmed? = nonprofit? && profile&.irs_confirmed_at.present?

  # --- What a donor reads -----------------------------------------------------

  # The first sentence of a receipt's tax statement, or nil when this kind of
  # nonprofit's receipts carry none.
  def status_sentence
    return unless deductible?

    number = ein_words ? ", EIN #{ein_words}" : ""
    return "#{legal_name} is a 501(c)(3) organization#{number}." if kind == "c3"

    "#{legal_name} is a tax-exempt organization#{number}, and donations to it are tax-deductible as the law allows."
  end

  # The whole statement for a donation with nothing received in exchange.
  def receipt_sentence = status_sentence && "#{status_sentence} #{NOTHING_RECEIVED}"

  # The statement the IRS requires when part of a payment is a donation:
  # what was paid, less the value of what was received.
  def benefit_sentence(deductible_cents:)
    return unless deductible?

    amount = ActiveSupport::NumberHelper.number_to_currency(deductible_cents / 100.0)
    "#{status_sentence} The amount of your payment that is deductible for federal income tax is limited to #{amount}, what you paid less the value of what you received."
  end

  # Under the donate button on a public page.
  def public_line
    return unless nonprofit?
    return "#{organization.name} is a 501(c)(3). Your donation is tax-deductible. A receipt comes by email." if kind == "c3"
    return "Your donation to #{organization.name} is tax-deductible as the law allows. A receipt comes by email." if deductible?

    "#{organization.name} is a nonprofit. A receipt comes by email."
  end

  # --- Its year ---------------------------------------------------------------

  # The month the year starts: January unless a nonprofit said otherwise.
  def year_start_month = nonprofit? ? (profile&.year_start_month || 1) : 1
  def calendar_year? = year_start_month == 1

  # The year a day falls in, first day to last.
  def year_containing(date = Date.current)
    first = Date.new(date.year, year_start_month, 1)
    first = first.prev_year if first > date
    first..(first.next_year - 1)
  end

  # "2026", or "Year ending June 30, 2027" when it isn't the calendar's.
  def year_name(range)
    calendar_year? ? range.first.year.to_s : "Year ending #{range.last.strftime('%B %-d, %Y')}"
  end

  # --- Letters, and the papers on file ---------------------------------------

  # What a year-end letter says under its list of donations, or nil when
  # this kind of nonprofit's receipts carry no tax sentence.
  def letter_sentence = status_sentence && "#{status_sentence} Except where shown, no goods or services were provided in exchange for these donations."

  # The letter's opening words: the organization's own, or the ones every
  # letter starts with.
  def letter_message(year)
    profile&.letter_message.presence ||
      "Thank you for supporting #{organization.name} in #{year}. Here are your donations for the year, for your records."
  end

  def signer_name = profile&.signer_name
  def signer_title = profile&.signer_title
  # "Lucille Tran, Board president"
  def signer_words = [ signer_name, signer_title ].compact.join(", ").presence

  def irs_letter = (profile.irs_letter if profile&.irs_letter&.attached?)

  # The state's sales tax exemption certificate, when one is on file.
  def certificate
    return unless nonprofit? && profile
    return unless profile.exemption_number.present? || profile.exemption_certificate.attached?

    Certificate.new(state: profile.exemption_state || state, number: profile.exemption_number, expires_on: profile.exemption_expires_on,
                    file: (profile.exemption_certificate if profile.exemption_certificate.attached?))
  end

  # --- Saying so ---------------------------------------------------------------

  # The one way the answer changes. `details` are the profile's own fields;
  # the legal name, EIN, and state go to the payer details. Saying No keeps
  # everything that was entered, for an answer changed by mistake.
  def answer!(nonprofit, by: nil, details: {}, payer: {})
    organization.transaction do
      was = organization.nonprofit
      organization.update!(nonprofit: nonprofit ? true : false)
      if nonprofit
        record = organization.nonprofit_profile || organization.build_nonprofit_profile
        record.assign_attributes(details)
        record.assign_attributes(answered_at: Time.current, answered_by: by) unless was && record.persisted?
        record.save!
        save_payer!(payer) if payer.values.any?(&:present?)
      end
    end
    self
  end

  private

  def save_payer!(payer)
    setting = organization.tax_setting || organization.build_tax_setting
    setting.legal_name = payer[:legal_name].to_s.squish.presence if payer.key?(:legal_name)
    setting.ein = payer[:ein] if payer[:ein].present?
    setting.state = UsStates.code(payer[:state]) if payer.key?(:state)
    setting.save!
  end
end
