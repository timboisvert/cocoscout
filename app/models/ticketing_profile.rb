# frozen_string_literal: true

# An organization's box office settings: whether it's switched on (a pilot
# flag a superadmin sets), its public address (/tickets/<slug>), and its defaults.
# Its pages' colors are its own (PageColors); the layout is the standard one.
class TicketingProfile < ApplicationRecord
  include HasWideImage
  include HasPageColors

  # Whether receipts carry the tax sentence is the organization's own answer
  # now (NonprofitStatus). The switch it replaced goes in a later release.
  self.ignored_columns += %w[donation_tax_receipts]

  # The box office's colors keep only what differs from the standard look,
  # so a color left at the standard one follows it if the standard changes.
  before_validation do
    PageColors::FIELDS.each { |key, column| self[column] = nil if self[column] == PageColors::DEFAULTS[key] }
  end

  FEE_MODES = %w[buyer org].freeze
  # Automatic withdrawal of the CocoScout balance to the theater's bank. Off
  # by default: money left here pays payout runs without a bank debit.
  AUTO_WITHDRAW = %w[off weekly after_shows].freeze
  # When the Door shows in the CocoScout app's menu (Ticketing settings →
  # Door): "smart" while a show is on (DoorTonight), or "always". Smart opens
  # door_hours_before the show, or the morning of show day when that's blank.
  DOOR_IN_APP = %w[smart always].freeze
  # The box office page's layout (Tim, 2026-10-18): dates first (this
  # weekend's shows, then every date by day) or a poster wall (one tile per
  # production, soonest first).
  # How prices read on the buyer's pages (Tim, 2026-11-11): all in ("$23.53
  # incl. taxes & fees"), or the ticket's own price with what a buyer pays
  # on top named beside it ("$20.00 + taxes & fees"; only the parts they
  # really pay: no "fees" when the organization absorbs them, no "tax" when
  # there's none added). A tap on the price, and the total, are all-in
  # either way.
  PRICE_DISPLAYS = %w[all_in base].freeze
  BOX_OFFICE_LAYOUTS = %w[dates posters].freeze
  BOX_OFFICE_LAYOUT_LABELS = { "dates" => "Dates first", "posters" => "Poster wall" }.freeze
  WELCOME_LINE_LIMIT = 160
  DOOR_HOURS_BEFORE = [ 1, 2, 3, 4, 6, 8, 12 ].freeze
  # Path words under /tickets that an org's slug must never shadow.
  RESERVED_SLUGS = %w[orders checkout embed embed-js v p go door api assets help admin pass-checkout my-pass donation-checkout donation my-tickets].freeze
  SLUG_FORMAT = /\A[a-z0-9][a-z0-9-]{1,48}[a-z0-9]\z/
  # Who sees sales (Ticketing settings → Who sees sales), by role
  # (TicketSalesAccess): a production team manager sees everything (who's
  # coming by name, comps too), the numbers and the link, or nothing; a
  # production team viewer the numbers or nothing; the cast the count and
  # the link for every date of their production, only the dates they're
  # cast in, or nothing.
  TEAM_MANAGER_SALES = %w[everything numbers nothing].freeze
  TEAM_VIEWER_SALES = %w[numbers nothing].freeze
  CAST_SALES = %w[production_cast show_cast nothing].freeze
  # The house limit (Ticketing settings → Comps; CompRules): none, or a
  # number per show or per day across everything.
  COMPS_LIMITS = %w[unlimited fixed].freeze

  belongs_to :organization
  has_many :short_links, as: :target, dependent: :destroy
  has_one :short_link, -> { canonical }, as: :target

  normalizes :slug, with: ->(s) { s.to_s.strip.downcase }
  normalizes :support_email, with: ->(e) { e.to_s.strip.downcase.presence }

  validates :slug, presence: true, uniqueness: { message: "is already another box office's address" },
                   format: { with: SLUG_FORMAT,
                             message: "can use lowercase letters, numbers, and dashes" }
  validate :slug_not_reserved
  validate :slug_not_someone_elses_old_address
  validates :default_fee_mode, inclusion: { in: FEE_MODES }
  validates :price_display, inclusion: { in: PRICE_DISPLAYS }
  # Cash at the door: priced the same as every other sale ("same", the
  # default: tax follows the organization's tax setting), or with the tax
  # held inside the price so a $20 ticket is $20 in cash (Tim, 2026-11-13).
  # A production and a date can each say otherwise
  # (TicketListing#effective_cash_tax).
  CASH_TAXES = %w[same included].freeze
  validates :cash_tax, inclusion: { in: CASH_TAXES }
  validates :auto_withdraw, inclusion: { in: AUTO_WITHDRAW }
  # Renewals and monthly payments (the 1.7 plan's §7): whether memberships
  # carry sales tax (none, the ticket tax, or a tax of their own), what a
  # buyer paying for a season or a pass over time can choose, and what
  # happens to the money when it isn't paid off.
  MEMBERSHIP_TAXES = %w[none tickets own].freeze
  PAY_OVER_TIME_CHOICES = %w[2 4 monthly].freeze
  PAY_OVER_TIME_UNPAID = %w[refund keep].freeze
  validates :membership_tax, inclusion: { in: MEMBERSHIP_TAXES }
  validates :pay_over_time_unpaid, inclusion: { in: PAY_OVER_TIME_UNPAID }
  validates :membership_tax_percent, numericality: { greater_than: 0, less_than_or_equal_to: 100 }, if: -> { membership_tax == "own" }
  validates :default_max_per_order, numericality: { only_integer: true, in: 1..100 }
  validates :support_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_nil: true
  # Days before a show that buyers get their reminder; nil sends none.
  validates :reminder_days_before, numericality: { only_integer: true, in: 1..30 }, allow_nil: true
  # The refund policy buyers see at checkout (RefundPolicy).
  validates :refund_policy, inclusion: { in: RefundPolicy::KINDS }
  validates :refund_window_hours, numericality: { only_integer: true, in: 0..RefundPolicy::MAX_HOURS }
  validates :refund_policy_note, length: { maximum: RefundPolicy::NOTE_LIMIT }
  validates :door_in_app, inclusion: { in: DOOR_IN_APP }
  validates :box_office_layout, inclusion: { in: BOX_OFFICE_LAYOUTS }
  validates :welcome_line, length: { maximum: WELCOME_LINE_LIMIT }
  validates :door_hours_before, inclusion: { in: DOOR_HOURS_BEFORE }, allow_nil: true
  # The kinds of event that go on sale on their own when a production sells
  # on CocoScout (Tim, 2026-12-12): Shows to start. A production can override
  # them (ProductionTicketing#event_types), and one date can answer for
  # itself (Show#tickets_mode). Kept in the event types' own order.
  before_validation { self.ticketed_event_types = EventTypes.all & Array(ticketed_event_types).map(&:to_s) }
  validates :team_manager_sales, inclusion: { in: TEAM_MANAGER_SALES }
  validates :team_viewer_sales, inclusion: { in: TEAM_VIEWER_SALES }
  validates :cast_sales, inclusion: { in: CAST_SALES }
  include CompRules
  validates :comps_limit, inclusion: { in: COMPS_LIMITS }
  validates :house_comps_period, inclusion: { in: CompRules::HOUSE_PERIODS }
  validates :team_comps_limit, :contract_comps_limit, inclusion: { in: CompRules::SIDE_LIMITS }
  validates :comps_per_show, :team_comps_per_show, :contract_comps_per_show, numericality: { only_integer: true, in: 0..10_000 }

  # What a production team role sees of its productions' sales.
  def team_level(role)
    case role
    when "manager" then { "everything" => :full, "numbers" => :numbers }[team_manager_sales]
    when "viewer" then (:numbers if team_viewer_sales == "numbers")
    end
  end

  # What the cast sees: the count and the link, or nothing.
  def cast_level
    :numbers unless cast_sales == "nothing"
  end

  # Who sees sales, read back in one sentence.
  def sharing_words
    manager = { "everything" => "everything", "numbers" => "the numbers and the link", "nothing" => "nothing" }[team_manager_sales]
    viewer = { "numbers" => "the numbers and the link", "nothing" => "nothing" }[team_viewer_sales]
    cast = { "production_cast" => "everyone on a production sees its dates' counts and links",
             "show_cast" => "the cast of each date sees its count and link",
             "nothing" => "the cast sees no ticket numbers" }[cast_sales]
    "Production team managers see #{manager}, production team viewers #{viewer}, and #{cast}."
  end

  def refund_policy_object
    RefundPolicy.of_profile(self)
  end

  before_validation :default_slug, on: :create
  # The address it's leaving keeps working (a redirect) and stays its own.
  before_update :remember_previous_slug, if: :will_save_change_to_slug?
  after_create_commit { ShortLink.canonical_for!(self) }

  # The org's profile, created (switched off) the first time anyone asks. Two
  # requests creating at once: the org's unique index keeps one; a theater
  # with the same name taking the address in that instant gets the next one.
  def self.for(organization)
    attempts = 0
    begin
      organization.ticketing_profile || organization.create_ticketing_profile!
    rescue ActiveRecord::RecordNotUnique
      existing = organization.reload.ticketing_profile
      return existing if existing

      attempts += 1
      retry if attempts < 3
      raise
    end
  end

  # The box office at an address: its current one, or one it used before
  # (moved: true, so the caller can redirect to the current address).
  def self.at_address(slug)
    slug = slug.to_s.downcase
    return nil if slug.blank?

    if (profile = find_by(slug: slug))
      [ profile, false ]
    elsif (profile = where("previous_slugs @> ?", [ slug ].to_json).first)
      [ profile, true ]
    end
  end

  def self.address_taken?(slug, except: nil)
    scope = except ? where.not(id: except.id) : all
    scope.where(slug: slug).or(scope.where("previous_slugs @> ?", [ slug ].to_json)).exists?
  end

  # An address made from a name that no other organization has or had: the
  # name in lowercase with dashes, and a number after it when it is taken.
  # `except`: the profile asking, whose own addresses don't count as taken.
  def self.address_from(name, except: nil)
    base = name.to_s.parameterize.first(40).delete_suffix("-").presence || "box-office"
    base = "#{base}-tickets" if RESERVED_SLUGS.include?(base) || base.length < 3
    candidate = base
    n = 1
    while address_taken?(candidate, except: except)
      n += 1
      candidate = "#{base}-#{n}"
    end
    candidate
  end

  # The address its organization's name makes today (the name may have
  # changed since the address was made).
  def suggested_address = self.class.address_from(organization&.name, except: self)

  # What stands in the way of this address for this page, as a sentence to
  # show; nil when it can have it. The same rules the validations hold.
  def address_problem(wanted)
    wanted = wanted.to_s.strip.downcase
    return "Enter an address." if wanted.blank?
    unless wanted.match?(SLUG_FORMAT)
      return "An address is 3 to 50 lowercase letters, numbers, and dashes, and it starts and ends with a letter or a number."
    end
    return "CocoScout uses that word for its own pages. Please choose another." if RESERVED_SLUGS.include?(wanted)
    return "Another organization has that address. Please choose another." if self.class.address_taken?(wanted, except: self)

    nil
  end

  def prices_before_extras?
    price_display == "base"
  end

  private

  def default_slug
    return if slug.present?

    self.slug = self.class.address_from(organization&.name)
  end

  def slug_not_reserved
    errors.add(:slug, "is reserved") if RESERVED_SLUGS.include?(slug)
  end

  def slug_not_someone_elses_old_address
    return if slug.blank?
    return unless self.class.where.not(id: id).where("previous_slugs @> ?", [ slug ].to_json).exists?

    errors.add(:slug, "is another box office's old address")
  end

  def remember_previous_slug
    old = slug_in_database
    self.previous_slugs = ((previous_slugs || []) | [ old ]) - [ slug ]
  end
end
