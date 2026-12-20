# frozen_string_literal: true

# Where CocoScout's money is headed, for superadmin Finances' Projections
# tab: the starting point and the numbers a projection is made from. All of
# it is read from the Month by month rows (CocoScoutFinances.monthly) and
# the bills on the Costs page, never counted a second way. The projecting
# itself happens on the page (controllers/lib/cocoscout_projection.js), so
# any number can be changed there and the rest follows. Nothing is saved.
#
#   the starting point  the last full month as it ended: earned, Stripe's
#                       share of it, building and running, and how far
#                       behind (or ahead) we are since we started
#   recent growth       the dollars added per month, averaged over the last
#                       few full months, added again each month
#   new Pro members     what Pro costs, and the tickets each one sells per
#                       month at our fee: on average, what the organizations
#                       that sold tickets in the last full month sold, App
#                       Review accounts left out. Card processing on a
#                       ticket comes in from the buyer and goes on to
#                       Stripe, at that month's rates.
#   one server          the compute lines on Amazon's latest bill, divided
#                       by the servers config/deploy.yml lists
#
# Tim chose the straight line over three months and the server's price
# from Amazon's bill on 2026-12-12, and asked that new customers be Pro
# members selling tickets ("we know what a Pro membership costs"). A
# percentage per month is one choice on the page, never the starting one,
# since from a base this small it compounds into numbers nobody believes.
class CocoScoutProjection
  WINDOWS = [ 3, 6 ].freeze
  DEFAULT_WINDOW = 3
  HORIZONS = [ 6, 12, 24 ].freeze
  DEFAULT_HORIZON = 12
  # The parts of an Amazon bill that pay for the servers themselves.
  COMPUTE_LINE = /Elastic Compute Cloud|Savings Plans? for AWS Compute/i
  DEPLOY_FILE = Rails.root.join("config/deploy.yml")

  def initialize(monthly: nil, give_back: nil, now: Time.current, deploy_file: DEPLOY_FILE)
    @monthly = monthly || CocoScoutFinances.monthly(now: now, give_back: give_back)
    @deploy_file = deploy_file
  end

  # Every full month, oldest first: the month under way is left out.
  def history
    @history ||= @monthly.reject { |row| row[:partial] }.reverse
  end

  # The last full month, where every projection starts.
  def base = history.last
  def any? = base.present?

  # The month under way: projected too, since it isn't over.
  def first_month = (base[:month] >> 1)

  # The month under way as it stands so far, from Month by month.
  def current_month = @monthly.find { |row| row[:partial] }

  # Since we started, through the last full month (Month by month's total,
  # less the month under way).
  def behind_cents = history.sum { |row| row[:kept_cents] }

  def earned_cents = base[:earned_cents]
  def stripe_cents = base[:stripe_cents]
  def fixed_cents = base[:fixed_cents]

  # Stripe's share of what we earned in the last full month, 0 to 1.
  def stripe_share
    earned_cents.positive? ? (stripe_cents.to_f / earned_cents).clamp(0.0, 1.0) : 0.0
  end

  # How fast what we earned grew over the last `months` full months:
  #   dollars_cents  the change per month, averaged (a straight line)
  #   percent        the month-over-month growth, averaged, or nil when a
  #                  month in the window earned nothing
  #   from, to       the first and last months the change is counted over
  def recent(months = DEFAULT_WINDOW)
    months = months.to_i.clamp(1, [ history.size - 1, 1 ].max)
    earned = history.last(months + 1).map { |row| row[:earned_cents] }
    return { months: months, dollars_cents: 0, percent: nil, from: base[:month], to: base[:month] } if earned.size < 2

    rates = earned.each_cons(2).map { |before, after| before.positive? ? after.to_f / before - 1 : nil }
    { months: months, dollars_cents: ((earned.last - earned.first) / months.to_f).round,
      percent: rates.all? ? rates.sum / rates.size : nil,
      from: history[-months][:month], to: base[:month] }
  end

  # The last full month, stream by stream (the Profit tab's numbers).
  def finances
    @finances ||= CocoScoutFinances.new(base[:month].strftime("%Y-%m"))
  end

  def tickets = base[:tickets].to_i

  # The organizations that sold tickets in the last full month, App Review
  # accounts left out.
  def ticket_sellers
    @ticket_sellers ||= Organization.where(id: finances.entries.where(entry_type: "ticket_fee").where.not(organization_id: nil).select(:organization_id))
                                    .includes(:owner).order(:name).to_a
                                    .reject { |org| org.owner&.email_address.to_s.downcase.end_with?("@#{SuperadminController::DEMO_EMAIL_DOMAIN}") }
  end

  # The tickets each of them sold, on average.
  def tickets_per_seller
    ticket_sellers.any? ? (tickets / ticket_sellers.size.to_f).round : 0
  end

  # Card processing per ticket: what buyers paid us for it, and what Stripe
  # charged us for it, in cents (they come out about even).
  def processing_in_per_ticket = per_ticket(income["ticket_processing"].to_i)
  def processing_out_per_ticket = per_ticket(-processing[:tickets].to_i)

  # Stripe's share of what Pro bills brought in, 0 to 1.
  def pro_stripe_share
    paid = income["subscription"].to_i
    paid.positive? ? (-processing[:pro].to_i).clamp(0, paid) / paid.to_f : 0.0
  end

  # The latest checked Amazon bill that says what its servers cost.
  def amazon_bill
    return @amazon_bill if defined?(@amazon_bill)

    @amazon_bill = CompanyExpense.confirmed.where(vendor: "Amazon").order(period_month: :desc, id: :desc)
                                 .find { |bill| compute_lines(bill).any? }
  end

  # What that bill spent on the servers themselves (CocoScout's share).
  def compute_cents
    bill = amazon_bill
    bill ? (compute_lines(bill).sum { |_, cents| cents.to_i } * bill.share_percent.to_d / 100).round.to_i : 0
  end

  # The servers config/deploy.yml lists, every role's hosts; nil when the
  # file can't be read.
  def servers
    return @servers if defined?(@servers)

    config = YAML.safe_load_file(@deploy_file, aliases: true)
    hosts = config.fetch("servers", {}).values.flat_map { |role| role.is_a?(Hash) ? Array(role["hosts"]) : Array(role) }
    @servers = hosts.uniq.size.nonzero?
  rescue SystemCallError, Psych::Exception, NoMethodError, KeyError
    @servers = nil
  end

  # One more server per month, at what each of ours costs today.
  def server_cost_cents
    servers && compute_cents.positive? ? (compute_cents / servers.to_f).round : 0
  end

  # The last full month's building and running, vendor by vendor, most
  # first: [["Amazon", cents], ...] (the bills on the Costs page).
  def building_lines
    month = base[:month].in_time_zone.all_month
    @building_lines ||= CompanyExpense.counted_in(month).each_with_object(Hash.new(0)) { |bill, by| by[bill.vendor] += bill.cents_in(month) }
                                      .reject { |_, cents| cents.zero? }.sort_by { |vendor, cents| [ -cents, vendor ] }
  end

  # What the page's script projects from. Money in cents.
  def to_config
    {
      first_month: first_month.iso8601,
      history: history.map { |row| { month: row[:month].iso8601, earned: row[:earned_cents], kept: row[:kept_cents] } },
      base: { earned: earned_cents, stripe: stripe_cents, fixed: fixed_cents, behind: behind_cents },
      current: (current_month && { month: current_month[:month].iso8601, earned: current_month[:earned_cents] }),
      windows: WINDOWS.index_with { |months| recent(months).slice(:dollars_cents, :percent, :from, :to).transform_values { |v| v.is_a?(Date) ? v.iso8601 : v } },
      members: { processing_in: processing_in_per_ticket, processing_out: processing_out_per_ticket, pro_share: pro_stripe_share.round(4) },
      defaults: {
        mode: "lately", window: DEFAULT_WINDOW, percent: 5, share: (stripe_share * 100).round(2),
        members: 0, tickets: tickets_per_seller, pro: SubscriptionPlan::PRO_MONTHLY_CENTS, fee: TicketPricing::PLATFORM_FEE_CENTS,
        every: 10, server: server_cost_cents, fixed: fixed_cents, horizon: DEFAULT_HORIZON
      }
    }
  end

  private

  def income
    @income ||= finances.by_type(:income).to_h
  end

  def processing
    @processing ||= finances.processing_cost_by_stream
  end

  def per_ticket(cents)
    tickets.positive? ? (cents / tickets.to_f).round(2) : 0
  end

  def compute_lines(bill)
    Array(bill.breakdown).select { |name, _| name.to_s.match?(COMPUTE_LINE) }
  end
end
