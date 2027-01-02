# frozen_string_literal: true

module Ticketing
  # Sales tax on a membership (the 1.7 plan's §7, "Sales tax on a
  # membership"). Ticketing settings → Renewals and monthly payments says
  # whether memberships carry it: none, the organization's ticket tax (its
  # rate, its name, and whether it's added on top or included), or a tax of
  # its own (a name on receipts and a percentage, added on top). Whether a
  # membership is taxable is the organization's call; nothing here decides.
  #
  #   quote    — the tax on an amount, today: a term's price, or one monthly
  #              payment (worked out on that payment, rounded to the cent)
  #   price!   — a membership not yet paid for gets its tax and its lines
  #   record!  — the permanent tax lines (TaxLine) once it's paid, so the
  #              Sales tax page, what's set aside, and Books see it. A monthly
  #              payment records its own lines on the membership the same way.
  #   reverse! — the part given back with a refund
  class MembershipTax
    def self.quote(organization, amount_cents)
      profile = TicketingProfile.for(organization)
      case profile.membership_tax
      when "tickets" then TaxCalculator.quote(TaxCalculator.rule_for(organization, "tickets"), amount_cents)
      when "own" then own(profile, amount_cents)
      else TaxCalculator::NONE
      end
    end

    # An exempt ticket rule leaves a line with no tax: a membership keeps none.
    def self.lines(organization, amount_cents)
      quote(organization, amount_cents).lines.reject(&:exempt).map do |line|
        { "name" => line.name, "rate_bps" => line.rate_bps, "jurisdiction" => line.jurisdiction, "included" => line.included,
          "base_cents" => line.base_cents, "tax_cents" => line.tax_cents, "tax_rate_id" => line.tax_rate&.id }
      end
    end

    def self.price!(membership)
      return membership unless membership.status == "pending"

      lines = lines(membership.organization, membership.price_cents)
      membership.update!(tax_lines: lines, tax_cents: lines.sum { |line| line["tax_cents"].to_i })
      membership
    end

    # lines: a monthly payment's own (as `lines` returns them); nil records
    # what the membership itself was priced with.
    def self.record!(membership, lines: nil, on: nil)
      own_lines = lines.nil?
      return if own_lines && TaxLine.exists?(taxable: membership)

      day = (on || membership.paid_at || Time.current).to_date
      (lines || membership.tax_lines).each do |line|
        next if line["tax_cents"].to_i.zero?

        TaxLine.create!(organization_id: membership.organization_id, taxable: membership, tax_rate_id: line["tax_rate_id"],
                        name: line["name"].presence || "Sales tax", rate_bps: line["rate_bps"].to_i, jurisdiction: line["jurisdiction"],
                        remitter: "organization", included: line["included"] == true, exempt: false,
                        base_cents: line["base_cents"].to_i, tax_cents: line["tax_cents"].to_i, sale_date: day, event_date: day)
      end
    end

    # A refund gives back tax_cents of the tax: a line against each original,
    # in proportion, dated today.
    def self.reverse!(membership, tax_cents)
      return if tax_cents.to_i <= 0

      originals = TaxLine.where(taxable: membership, reversal_of_id: nil).where("tax_cents > 0").order(:id).to_a
      return if originals.empty?

      TicketPricing.share(tax_cents, originals.map(&:tax_cents)).each_with_index do |back, index|
        next if back.zero?

        line = originals[index]
        TaxLine.create!(line.attributes.except("id", "created_at", "updated_at")
                            .merge("base_cents" => -(line.base_cents * back.to_r / line.tax_cents).round, "tax_cents" => -back,
                                   "sale_date" => Date.current, "event_date" => Date.current, "reversal_of_id" => line.id))
      end
    end

    # "Sales tax 10.25%", for a line on a checkout or a receipt.
    def self.label(lines)
      first = Array(lines).first or return "Sales tax"
      "#{first['name']} #{format('%g', first['rate_bps'].to_i / 100.0)}%"
    end

    def self.own(profile, amount_cents)
      bps = (profile.membership_tax_percent.to_d * 100).round
      return TaxCalculator::NONE unless bps.positive?

      TaxCalculator::Result.new(mode: "added", lines: [
        TaxCalculator::Line.new(tax_rate: nil, name: profile.membership_tax_name.presence || "Sales tax", rate_bps: bps, jurisdiction: nil,
                                remitter: "organization", included: false, exempt: false, exemption_reason: nil,
                                base_cents: amount_cents, tax_cents: ((amount_cents * bps) + 5_000) / 10_000)
      ])
    end
    private_class_method :own
  end
end
