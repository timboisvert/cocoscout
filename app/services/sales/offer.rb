# frozen_string_literal: true

module Sales
  # The offer (Tim, 2026-12-16): months of CocoScout Pro with no monthly fee
  # for an organization that signs up by a day. Nonprofits get more, and are
  # told "no monthly fee", never Pro. Only the monthly fee: ticket fees, card
  # processing, and the fees for people paid still apply.
  #
  # Set once, in Sales, The offer. A lead keeps the one its emails named,
  # whatever changes after.
  Offer = Data.define(:months, :nonprofit_months, :ends_on, :on) do
    const_set(:KEY, "sales_offer")
    const_set(:FIRST, { "months" => 3, "nonprofit_months" => 6, "ends_on" => "2027-04-30", "on" => true }.freeze)
    const_set(:WORDS, %w[no one two three four five six seven eight nine ten eleven twelve].freeze)

    def self.from(saved)
      new(months: saved["months"].to_i, nonprofit_months: saved["nonprofit_months"].to_i, ends_on: Date.iso8601(saved["ends_on"]), on: saved["on"] != false)
    end

    def self.current = from(self::FIRST.merge(JSON.parse(SystemSetting.get(self::KEY, "{}"))))
    # What this lead's emails named, else today's.
    def self.for(lead) = lead.offer.present? ? from(lead.offer) : current
    def self.words(number) = self::WORDS[number] || number.to_s

    def self.save!(months:, nonprofit_months:, ends_on:, on: true)
      SystemSetting.set(self::KEY, { months: months, nonprofit_months: nonprofit_months, ends_on: ends_on.iso8601, on: on }.to_json)
    end

    def open?(today = Date.current) = on && ends_on >= today
    def months_for(lead) = lead.nonprofit? ? nonprofit_months : months
    def kept = { "months" => months, "nonprofit_months" => nonprofit_months, "ends_on" => ends_on.iso8601, "on" => true }

    # The organization's free months begin: once for each organization, and
    # never on top of Pro it already has. Returns the day they end, or nil.
    def self.start!(lead, organization, months: nil, by: nil)
      offer = self.for(lead)
      return nil if lead.offer_started_at || !offer.open? || organization.on_paid_plan?
      return nil if Lead.where(organization: organization).where.not(offer_started_at: nil).exists?

      count = months || offer.months_for(lead)
      organization.update!(comped_indefinitely: false, comped_until: count.months.from_now.end_of_day)
      lead.update!(offer_started_at: Time.current, offer: lead.offer || offer.kept)
      lead.note!("offer", "#{words(count).capitalize} free months started, through #{organization.comped_until.strftime('%B %-d, %Y')}.", by: by)
      organization.comped_until.to_date
    end
  end
end
