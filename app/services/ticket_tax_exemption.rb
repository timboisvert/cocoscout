# frozen_string_literal: true

# Sales tax on a nonprofit's tickets, as one question for the whole box
# office (1.6, Nonprofits): "Do you collect sales tax on tickets?" Yes;
# no, every ticket sale is exempt; or some productions and dates are
# exempt and some are not. CocoScout never decides it: the state does, and
# the organization answers.
#
# Underneath, an exemption is a tax rule marked exempt with its reason
# (TaxRule, TaxCalculator): the organization's default rule when every
# sale is exempt, or a rule for one production or one date. An exempt
# sale carries no tax line at checkout, and is still counted for a return
# that requests exempt sales. The certificate is kept with the
# organization (NonprofitStatus#certificate), never here.
class TicketTaxExemption
  ANSWERS = %w[none all some].freeze
  REASONS = [
    "Our state exempts a nonprofit's admissions",
    "Our city or county exempts a nonprofit's admissions",
    "Our state exempts a nonprofit's fundraising events",
    "Our state doesn't tax admissions"
  ].freeze
  OTHER = "other"
  # For a select: each reason, then "Another reason", which is typed.
  CHOICES = (REASONS.map { |reason| [ reason, reason ] } + [ [ "Another reason", OTHER ] ]).freeze

  class Error < StandardError; end

  attr_reader :organization

  def initialize(organization)
    @organization = organization
  end

  def profile = @profile ||= TicketingProfile.for(organization)
  def answer = profile.ticket_tax_exemptions.presence_in(ANSWERS) || "none"
  def all? = answer == "all"
  def some? = answer == "some"
  def default_rule = organization.tax_rules.find_by(money_kind: "tickets", scope_type: nil)
  # Why every ticket sale is exempt, when it is.
  def reason = (default_rule&.exemption_reason if all?)

  # The whole box office's answer. Going back to Yes keeps the tax the
  # organization entered before; a production's or a date's own exemption
  # stands only while the answer is "some".
  def answer!(to, reason: nil)
    raise Error, "Choose one of the three answers." unless ANSWERS.include?(to)
    raise Error, "Choose why your ticket sales are exempt." if to == "all" && reason.blank?

    TaxRule.transaction do
      rule = default_rule
      if to == "all"
        rule ||= organization.tax_rules.build(money_kind: "tickets")
        rule.update!(exempt: true, exemption_reason: reason.to_s.squish.first(200))
      elsif rule&.exempt?
        # Back to its rates, or to no rule when no tax was ever entered.
        Array(rule.tax_rate_ids).any? ? rule.update!(exempt: false, exemption_reason: nil) : rule.destroy!
      end
      scoped_rules.destroy_all unless to == "some"
      profile.update!(ticket_tax_exemptions: to)
    end
    self
  end

  # One production's or one date's rule, when it has its own.
  def rule_for(scope) = organization.tax_rules.find_by(money_kind: "tickets", scope_type: scope.class.polymorphic_name, scope_id: scope.id)
  def exempt?(scope) = rule_for(scope)&.exempt? || false

  # Is this date exempt, whoever said so: itself, its production, or the box office?
  def exempt_on?(listing) = all? || (some? && (exempt?(listing) || exempt?(listing.production)))

  # A production or a date says its tickets are exempt, or stops saying so.
  def set!(scope, exempt:, reason: nil)
    raise Error, "Your box office collects sales tax on every date. Change that answer first, on Sales tax on your tickets." unless some?

    rule = rule_for(scope)
    return rule&.destroy! unless exempt
    raise Error, "Choose why these tickets are exempt." if reason.blank?

    rule ||= organization.tax_rules.build(money_kind: "tickets", applies_to: scope)
    rule.update!(exempt: true, exemption_reason: reason.to_s.squish.first(200), tax_rate_ids: [])
    rule
  end

  # "Why" as chosen in a form: one of the reasons, or the words typed for another.
  def self.reason_from(choice, other)
    choice == OTHER ? other.to_s.squish.presence : choice.to_s.presence_in(REASONS)
  end

  private

  def scoped_rules = organization.tax_rules.where(money_kind: "tickets", scope_type: %w[Production TicketListing], exempt: true)
end
