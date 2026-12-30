# frozen_string_literal: true

# What someone is paid for a shift that covers more than one role (Tim,
# 2026-12-29): front of house at $20 per hour and bartender at $13 per hour
# with tips is $20 per hour and the bar's tips, whichever role was chosen
# first.
#
# Pay has two parts that are decided apart, the rate and the tips, and both
# come from the set of roles, never from their order. The organization
# chooses the rule (Staffing settings, organizations.two_roles_pay); a
# shift can have its own choice (shifts.pay_choice), a custom rate included.
#
#   pay = ShiftPay.for(shift, member: member)
#   pay.result.rate_role   # the role whose rate prices the hours
#   pay.result.tips_role   # the role the shift counts in for tips, or nil
#   pay.result.words       # "$20.00/hr + Bartender tips"
#
# A shift with a role paid per shift among hourly ones keeps its first
# role's pay: a flat amount and an hourly rate do not compare.
class ShiftPay
  WAYS = {
    "higher_tips" => "Higher rate, plus tips if either role earns them",
    "higher_only" => "Higher rate only, with tips only if the higher-paid role earns them",
    "lower_tips" => "Lower rate, plus tips if either role earns them",
    "ask" => "Ask every time"
  }.freeze
  DEFAULT = "higher_tips"
  RULES = %w[higher_tips higher_only lower_tips].freeze

  Option = Data.define(:key, :rate_role, :rate_cents, :flat, :tips_role, :custom) do
    def tips? = !tips_role.nil?

    def rate_words
      return "no rate set" if rate_cents.nil?

      "#{ActiveSupport::NumberHelper.number_to_currency(rate_cents / 100.0)}/#{flat ? 'shift' : 'hr'}"
    end

    # "$20.00/hr + Bartender tips", "$20.00/hr, no tips"
    def words = tips? ? "#{rate_words} + #{tips_role.name} tips" : "#{rate_words}, no tips"

    # "Front of house rate, Bartender tips"
    def why
      rate = custom ? "A rate you entered" : "#{rate_role.name} rate"
      tips? ? "#{rate}, #{tips_role.name} tips" : rate
    end
  end

  attr_reader :organization, :roles, :member, :choice

  def self.for(shift, member: nil)
    new(organization: shift.organization, roles: [ shift.house_role ] + shift.additional_roles.to_a, member: member, choice: shift.pay_choice)
  end

  # What a form sent for a shift's own choice, ready to keep: nil when it
  # is the organization's rule (nothing to keep).
  def self.choice_from(raw, organization)
    way = raw[:pay_way].to_s
    if way == "custom"
      cents = OrganizationStaffMember.rate_cents_from(raw[:pay_rate])
      return nil unless cents&.positive?

      { "way" => "custom", "rate_cents" => cents, "tips" => raw[:pay_tips].to_s == "1" }
    elsif RULES.include?(way) && way != organization.two_roles_pay
      { "way" => way }
    end
  end

  def initialize(organization:, roles:, member: nil, choice: nil)
    @organization = organization
    @roles = roles.compact.uniq
    @member = member
    @choice = (choice || {}).to_h.stringify_keys
  end

  def doubled? = roles.size > 1
  def rule = WAYS.key?(organization.two_roles_pay) ? organization.two_roles_pay : DEFAULT
  def ask? = rule == "ask"
  def custom? = choice["way"] == "custom" && choice["rate_cents"].to_i.positive?

  # A flat amount among hourly rates: nothing to compare, the first role pays.
  def mixed? = roles.map(&:flat?).uniq.size > 1

  # The way in force: the shift's own, else the organization's. While the
  # organization asks every time and nobody has chosen, pay is worked out
  # the default way and needs_choice? says so.
  def way
    return "custom" if custom?
    return choice["way"] if RULES.include?(choice["way"])

    ask? ? DEFAULT : rule
  end

  def needs_choice? = doubled? && !mixed? && ask? && choice["way"].blank?

  # The shift's pay is not what the organization's rule would give.
  def overridden? = doubled? && !ask? && (custom? || (RULES.include?(choice["way"]) && option(choice["way"]) != option(rule)))

  def result
    return custom_option if custom?

    option(way)
  end

  # The other combinations, each once, for Change.
  def options
    ([ rule ] + RULES).uniq.select { |key| RULES.include?(key) }.map { |key| option(key) }.uniq { |one| [ one.rate_role.id, one.tips_role&.id ] }
  end

  def option(key)
    rate_role = rate_role_for(key)
    tips_role = key == "higher_only" ? (rate_role if shares?(rate_role)) : ([ rate_role ] + roles).find { |role| shares?(role) }
    Option.new(key: key, rate_role: rate_role, rate_cents: cents_for(rate_role), flat: rate_role.flat?, tips_role: tips_role, custom: false)
  end

  private

  def custom_option
    Option.new(key: "custom", rate_role: rate_role_for(DEFAULT), rate_cents: choice["rate_cents"].to_i, flat: false,
               tips_role: (roles.find { |role| shares?(role) } if choice["tips"]), custom: true)
  end

  # Highest or lowest by what this person is paid for each role; a tie
  # goes to the role listed first, so the answer never depends on which
  # of two equal roles was added second.
  def rate_role_for(key)
    return roles.first if !doubled? || mixed?

    ranked = roles.each_with_index.sort_by { |role, i| [ cents_for(role).to_i * (key == "lower_tips" ? 1 : -1), role.name.to_s, i ] }
    ranked.first.first
  end

  def cents_for(role)
    if role.flat?
      member ? member.flat_cents_for(role) : role.default_flat_rate_cents
    else
      member ? member.rate_cents_for(role) : role.default_hourly_rate_cents
    end
  end

  def shares?(role)
    @tip_rule = organization.tip_rule unless defined?(@tip_rule)
    @tip_rule&.enabled? == true && @tip_rule.shares?(role.id)
  end
end
