# frozen_string_literal: true

class Organization < ApplicationRecord
  include PayoutScheduling
  # Payee-side Stripe Connect state, so an org can receive its own money (leftover
  # course revenue CocoScout holds) to its bank — same rail as Person/Contractor.
  include StripeConnectable
  include StaffingDayParts
  include IssuesInvoices
  include Monogram

  belongs_to :owner, class_name: "User"
  belongs_to :books_locked_by, class_name: "User", optional: true
  belongs_to :books_categories_set_up_by, class_name: "User", optional: true
  # Who sold CocoScout to them (Superadmin, Sales). Never shown to them.
  has_many :sales_assignments, dependent: :delete_all
  has_many :audition_cycles, dependent: :destroy
  # CocoScout's bills to it, and its monthly statements. CocoScout's own
  # records of money it earned keep their amounts if the org is ever deleted.
  has_many :billing_invoices, dependent: :destroy
  has_many :org_statements, dependent: :destroy
  has_many :cocoscout_ledger_entries, class_name: "CocoScoutLedgerEntry", dependent: :nullify
  has_many :stripe_balance_transactions, dependent: :nullify
  # "What they do" and "Good for", as this organization's team words them.
  has_many :casting_labels, dependent: :destroy
  has_many :saved_lineups, dependent: :destroy
  # One pool for every production, or one each, until 1.5.2 gave every pool
  # both questions (TalentPool). The columns go in a later release.
  self.ignored_columns += %w[talent_pool_mode organization_talent_pool_id]
  # Whether it is a nonprofit is `nonprofit`, read through NonprofitStatus.
  # The checkbox under Books it replaced (1.6) goes in a later release.
  self.ignored_columns += %w[books_nonprofit]
  has_one :nonprofit_profile, dependent: :destroy
  has_many :funds, dependent: :destroy
  has_many :donation_campaigns, dependent: :destroy
  has_many :donation_letters, dependent: :destroy
  has_many :productions, dependent: :destroy
  # After the productions, whose auditions name them.
  has_many :talent_pools, dependent: :destroy
  has_many :contracts, dependent: :destroy
  has_many :contractors, dependent: :destroy
  has_many :follower_email_blocks, dependent: :destroy
  # What the organization offers its productions (Organization settings →
  # Services): booth tech, ticket taking, a projector. Contracts pick from it.
  has_many :house_services, dependent: :destroy
  # The images and words it expects every production to have (AssetSpec).
  has_many :asset_specs, dependent: :destroy
  # Where this org sells tickets, named in Money settings and picked per line
  # when a show's ticket sales are entered.
  has_many :ticket_sources, dependent: :destroy
  has_many :payout_schemes, dependent: :destroy
  has_many :team_invitations, dependent: :destroy
  has_many :organization_roles, dependent: :destroy
  has_many :users, through: :organization_roles
  has_many :locations, -> { not_joined }, dependent: :destroy, inverse_of: :organization
  has_many :casting_tables, dependent: :destroy
  # Staffing module
  has_many :house_roles, dependent: :destroy
  has_many :departments, dependent: :destroy
  has_many :staff_activations, dependent: :destroy
  has_many :performer_activations, dependent: :destroy
  has_many :staff_time_entries, dependent: :destroy
  has_many :stipends, dependent: :destroy
  has_many :organization_staff_members, dependent: :destroy
  has_many :shifts, dependent: :destroy
  has_many :show_changes, dependent: :delete_all
  has_many :date_changes, dependent: :delete_all
  has_many :staffing_finalizations, dependent: :destroy
  has_many :staff_schedule_removals, dependent: :destroy
  has_many :staff_agreement_templates, dependent: :destroy
  # Taxes: the org's payer details (for 1099s) and the W-9s its staff gave it.
  has_one :tax_setting, class_name: "OrganizationTaxSetting", dependent: :destroy
  has_many :w9_submissions, dependent: :destroy
  has_many :tax_form_1099s, dependent: :destroy
  has_many :tax_document_accesses, dependent: :destroy
  # The staff agreement this org requires staff to sign (if any). Nil = not required.
  belongs_to :required_staff_agreement_template, class_name: "StaffAgreementTemplate", optional: true
  has_many :agreement_templates, dependent: :destroy
  has_many :contract_templates, dependent: :destroy
  has_many :questionnaires, dependent: :destroy
  has_many :org_payouts, dependent: :destroy
  has_many :payout_ledger_entries, dependent: :destroy
  has_many :payout_batches, dependent: :destroy
  # The books (see LedgerPosting). Entries are permanent, so deleting an org
  # clears them in bulk, lines first — the order these are declared in.
  has_many :ledger_month_balances, dependent: :delete_all
  has_one :books_rollup, dependent: :delete
  has_many :journal_lines, dependent: :delete_all
  has_many :journal_entries, dependent: :delete_all
  has_many :money_records, dependent: :destroy
  has_many :integrations, dependent: :destroy
  # The API (plan: ~/.claude/plans/cocoscout-api.md).
  has_many :api_keys, dependent: :destroy
  has_many :webhook_endpoints, dependent: :destroy
  has_many :website_forms, dependent: :destroy
  has_many :bills, dependent: :destroy
  # The invoices it wrote to anyone. A contract payment's invoice is a row in
  # the same table (Invoice, kind "contract") that reads everything from its
  # payment, so it belongs in none of the lists and totals these feed.
  has_many :invoices, -> { standalone }, dependent: :destroy
  has_many :contract_invoices, -> { for_contracts }, class_name: "Invoice", dependent: :destroy
  has_many :bank_statement_imports, dependent: :destroy
  has_many :books_downloads, dependent: :destroy
  has_many :bank_statement_lines, dependent: :destroy
  has_many :bank_rules, dependent: :destroy
  has_many :bank_rule_dismissals, dependent: :destroy
  has_many :register_days, dependent: :destroy
  has_one :tip_rule, dependent: :destroy
  has_many :ledger_accounts, dependent: :delete_all
  # Ticketing. Orders go before listings (a listing with orders refuses to be
  # destroyed on its own), and tax lines before the rates they name.
  has_many :ticket_refunds, dependent: :delete_all
  has_many :ticket_orders, dependent: :destroy
  has_many :ticket_listings, dependent: :destroy
  # Mailing lists (V1.1): followers, their lists and segments, and emails to them.
  has_many :follower_emails, dependent: :destroy
  has_many :segments, dependent: :destroy
  # Its own lists. A contractor's box at its checkout (MailingList#contractor)
  # is not one of them (Tim, 2026-12-07: "It's not really our list, it's
  # their list"): the people who tick it follow the contractor.
  has_many :mailing_lists, -> { where(contractor_id: nil) }, dependent: :destroy
  # The boxes its checkout offers for the contractors whose tickets it sells.
  has_many :contractor_boxes, -> { where.not(contractor_id: nil) }, class_name: "MailingList", dependent: :destroy
  has_many :followers, dependent: :destroy
  has_many :balance_withdrawals, dependent: :delete_all
  has_many :balance_top_ups, dependent: :delete_all
  has_many :ticket_discount_codes, dependent: :destroy
  has_many :ticket_gift_certificates, dependent: :destroy
  has_many :ticket_gift_certificate_batches, dependent: :destroy
  has_many :donation_thank_yous, dependent: :destroy
  has_many :ticket_products, dependent: :destroy
  has_many :ticketing_access_grants, dependent: :delete_all
  has_many :ticket_sales_viewers, dependent: :delete_all
  has_many :ticketing_notification_logs, dependent: :delete_all
  has_one :ticketing_profile, dependent: :destroy
  has_many :seat_charts, dependent: :destroy
  has_many :ticket_sets, dependent: :destroy
  has_many :ticket_donations, dependent: :destroy
  has_many :ticket_membership_levels, dependent: :destroy
  has_many :ticket_membership_perks, dependent: :destroy
  has_many :ticket_memberships, dependent: :destroy
  has_many :ticket_subscriptions, dependent: :destroy
  has_many :ticket_buyer_verifications, dependent: :destroy
  has_many :ticket_passes, dependent: :destroy
  has_many :tax_lines, dependent: :delete_all
  has_many :tax_rules, dependent: :delete_all
  has_many :tax_rates, dependent: :delete_all
  has_many :sales_tax_remittances, dependent: :delete_all
  has_many :sales_tax_schedules, dependent: :delete_all
  has_and_belongs_to_many :people

  has_one_attached :logo
  # A wide picture across the top of every newsletter, in place of the logo
  # (Newsletters settings, Email look).
  has_one_attached :email_banner

  # Subscription tiers. "free" is the Producer plan (default, for solo producers
  # and small teams); "paid" is the Pro plan. See #on_paid_plan?
  # for the access gate.
  enum :subscription_tier, { free: "free", paid: "paid" }, default: :free, prefix: :tier

  # Customer-facing plan names.
  TIER_NAMES = { "free" => "Producer", "paid" => "Pro" }.freeze

  # Modules that require the Pro tier. Everything else (Shows,
  # Casting, Auditions, Availability, basic Sign-ups, Messages, Contacts,
  # Documents, and Courses) is included on the Producer plan.
  # Newsletters (:mailing_lists) left this list with its step 3 (Tim,
  # 2026-12-06): the section is on every plan, and the plan changes only
  # what an email costs (FollowerEmailAllowance).
  PAID_FEATURES = %i[money contracts staffing casting_table reports agreements ticketing services].freeze

  # Producer plan may schedule at most this many (non-canceled) shows/events per
  # calendar month, counting every event type including rehearsals.
  FREE_MONTHLY_EVENT_LIMIT = 6

  # Producer plan may run at most this many active, schedulable productions
  # (courses don't count — they're free with a per-transaction fee).
  FREE_PRODUCTION_LIMIT = 1

  validates :name, presence: true
  validates :settlement_day_mode, inclusion: { in: %w[smart calendar] }
  validates :settlement_day_starts_at, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 24 }
  # The clock the organization's pages, forms, notices and reminders read in
  # (TimeZones). Central unless it picked another.
  validates :time_zone, inclusion: { in: ->(_) { ActiveSupport::TimeZone.all.map(&:name) }, message: "isn't a time zone we know" }

  # Whether staff must sign an agreement before working here. A required pointer to
  # an inactive/deleted template counts as "not required" (defensive).
  # Staff must hand over a W-9 unless the org has turned that off in
  # Whether it is a nonprofit, and everything that goes with the answer. The
  # one place any part of the app requests it.
  def nonprofit_status = NonprofitStatus.new(self)

  # Staffing → Settings → Taxes. On by default: every house staffer is a
  # contractor, and the org needs a W-9 to send them a 1099.
  def requires_w9?
    tax_setting.nil? || tax_setting.w9_required?
  end

  def requires_staff_agreement?
    required_staff_agreement_template&.active? || false
  end

  # The org's default answer to "how may a contractor pay us?" Online (the
  # Stripe pay link) is always available; this is the offline methods the org
  # normally accepts on top of it. Each contract inherits and can override.
  def default_contract_payment_methods
    ([ "online" ] + (Array(self[:default_contract_payment_methods]) & Contract::OFFLINE_PAYMENT_METHODS)).uniq
  end

  def default_offline_payment_methods
    default_contract_payment_methods - [ "online" ]
  end

  # Offline/"other" ways this org reports paying people outside CocoScout's Stripe
  # rail. Stored as a plain list; filtered to the known manual methods so a stale
  # value can never widen what's offered.
  def enabled_offline_payout_methods
    Array(self[:enabled_offline_payout_methods]) & ShowPayoutLineItem::MANUAL_PAYMENT_METHODS
  end

  # The subset a manager may hand-pick when recording a single offline payment on a
  # payout — excludes "historical", which is a bulk back-fill marker, not a method
  # the org actively pays with.
  def offline_payout_method_choices
    enabled_offline_payout_methods & %w[cash check zelle venmo other]
  end

  # --- Contract-signing notifications ----------------------------------------
  # The managers the org explicitly chose to notify when a contract is signed.
  # Empty means nobody is notified (the feature is off until someone's picked).
  def contract_notification_user_ids
    Array(self[:contract_notification_user_ids]).map(&:to_i)
  end

  # Users who may be chosen as contract-notification recipients — the org's
  # managers plus the owner (a manager implicitly, but not always a role row).
  def contract_notification_manager_users
    ids = organization_roles.where(company_role: "manager").pluck(:user_id)
    ids << owner_id if owner_id
    User.where(id: ids.uniq.compact)
  end

  # The Person recipients to message when a contract is signed — only the chosen
  # managers, intersected with the current manager set so a removed manager drops
  # out. Empty selection sends to no one.
  def contract_notification_recipients
    ids = contract_notification_user_ids
    return [] if ids.empty?

    contract_notification_manager_users.where(id: ids).filter_map(&:person)
  end

  # --- Payout-run notifications ----------------------------------------------
  # The managers the org chose to email when a payout run is submitted (funded).
  # Empty means nobody is emailed. Draws from the same manager pool as contract
  # notifications; intersecting keeps removed managers from lingering.
  def payout_notification_user_ids
    Array(self[:payout_notification_user_ids]).map(&:to_i)
  end

  def payout_notification_users
    ids = payout_notification_user_ids
    return User.none if ids.empty?

    contract_notification_manager_users.where(id: ids)
  end

  # --- Billing contacts -------------------------------------------------------
  # Who gets CocoScout's bills, receipts and monthly statements: the managers
  # ticked on the Billing & Plan tab plus any other addresses typed there.
  # Nobody chosen means the owner (Tim, 2026-10-06). Chosen managers are
  # intersected with the current manager pool, so a removed manager drops out.
  BillingContact = Struct.new(:email, :first_name)

  def billing_contact_user_ids
    Array(self[:billing_contact_user_ids]).map(&:to_i)
  end

  def billing_contact_emails
    Array(self[:billing_contact_emails]).map(&:to_s)
  end

  def billing_contacts
    first_name = ->(user) { user.person&.name.to_s.split.first.presence || "there" }
    users = billing_contact_user_ids.any? ? contract_notification_manager_users.where(id: billing_contact_user_ids).order(:id).to_a : []
    contacts = users.map { |u| BillingContact.new(u.email_address, first_name.call(u)) } +
               billing_contact_emails.map { |e| BillingContact.new(e, "there") }
    contacts = contacts.select { |c| c.email.present? }.uniq(&:email)
    return contacts if contacts.any?
    return [] if owner&.email_address.blank?

    [ BillingContact.new(owner.email_address, first_name.call(owner)) ]
  end

  # Saves the Billing & Plan tab's choices. Addresses must look like emails;
  # ids outside the manager pool are dropped. Stripe's customer email follows
  # the first contact, so Stripe's own payment-problem emails reach them too.
  def save_billing_contacts!(user_ids:, emails:)
    emails = Array(emails).map { |e| e.to_s.strip.downcase }.compact_blank.uniq
    bad = emails.reject { |e| e.match?(URI::MailTo::EMAIL_REGEXP) }
    raise ArgumentError, "#{bad.first} isn't an email address." if bad.any?

    allowed = contract_notification_manager_users.pluck(:id)
    update!(billing_contact_user_ids: Array(user_ids).map(&:to_i) & allowed, billing_contact_emails: emails)
    BillingContactsStripeSyncJob.perform_later(id) if stripe_customer_id.present?
  end

  # --- Contract signature deadlines -------------------------------------------
  # How long a signature request stays valid. Every request gets a deadline —
  # a promise that a contract expires has to be true, or people learn it isn't.
  SIGNATURE_EXPIRY_CHOICES = [ 7, 14, 30 ].freeze

  def signature_expiry_days
    days = self[:signature_expiry_days].to_i
    SIGNATURE_EXPIRY_CHOICES.include?(days) ? days : 14
  end

  # --- Staffing notifications -------------------------------------------------
  # The managers the org chose to message about staffing events (today: a staff
  # member declining a shift). Same manager pool as the other lists; empty means
  # nobody is notified.
  def staffing_notification_user_ids
    Array(self[:staffing_notification_user_ids]).map(&:to_i)
  end

  def staffing_notification_recipients
    ids = staffing_notification_user_ids
    return [] if ids.empty?

    contract_notification_manager_users.where(id: ids).filter_map(&:person)
  end

  before_create :generate_invite_token
  # CocoScout's superadmins hear about every new organization (SuperadminNotices).
  # An organization made for a contractor (ContractLanding) arrives quietly:
  # nobody chose to start it, so nobody is told it started.
  after_create_commit { SuperadminNotices.organization_created(self) unless made_for_contractor? }
  # Someone who now runs an organization can connect the contracts they're
  # the contractor on to it: they're notified once (ContractConnections.offer!).
  after_create_commit :offer_owner_their_contracts, unless: :made_for_contractor?
  # Every organization starts with the same few segments (SegmentStarters).
  after_create_commit { SegmentStarters.ensure!(self) }
  # One of Sales' leads, signing up (Superadmin, Sales).
  after_create_commit { Sales::Linker.organization_created(self) }

  # Made by CocoScout for a contractor who ran no organization, so their
  # contract had one to live in (ContractLanding).
  def made_for_contractor? = made_for_contractor_at.present?

  def offer_owner_their_contracts
    ContractConnections.offer_all_for(owner)
  rescue StandardError => e
    Rails.logger.error("[Organization] #{id} offer to connect: #{e.class}: #{e.message}")
  end

  # Generate or ensure invite token exists
  def ensure_invite_token!
    if invite_token.blank?
      generate_invite_token
      save!
    end
    invite_token
  end

  # Check if a user is the owner
  def owned_by?(user)
    owner_id == user&.id
  end

  # Contact email for Stripe Connect onboarding prefill (the owner's login email).
  def email
    owner&.email_address
  end

  # Get the user's role in this organization
  def role_for(user)
    return "owner" if owned_by?(user)

    organization_roles.find_by(user: user)&.company_role || "member"
  end

  # Check if user can manage this organization
  def manageable_by?(user)
    owned_by?(user) || organization_roles.exists?(user: user, company_role: "manager")
  end

  # Services a show needs (after-V1 #6) are Pro and the managers', and absent
  # rather than locked without Pro: they only set up contracts and staffing.
  def services_available_to?(user)
    return false unless feature_available?(:services)

    user&.superadmin? || manageable_by?(user)
  end

  # ---- Newsletters: the email look ------------------------------------------

  # The look of its emails to followers, where replies go, and its mailing
  # address (EmailLook). The constants stay reachable as
  # Organization::EMAIL_ACCENTS and the rest.
  include EmailLook

  # Its own templates (Newsletters, Templates). The starters that come with
  # CocoScout are NewsletterStarters.
  has_many :newsletter_templates, dependent: :destroy

  # ---- Subscription / entitlements ------------------------------------------

  # Single source of truth for Pro access. True when comped (indefinitely or
  # within a comp window) or holding an access-granting Stripe subscription.
  # past_due still grants access so a failed renewal doesn't lock people out
  # instantly (surfaced as a warning banner instead).
  def on_paid_plan?
    return true if comped_indefinitely?
    return true if comped_until.present? && comped_until.future?
    return true if pro_on_monthly_bill?

    subscription_status.in?(%w[active trialing past_due])
  end

  # Pro paid month by month on the one monthly bill, beside the usage (Tim,
  # 2026-11-01), rather than on a Stripe subscription of its own.
  def pro_on_monthly_bill?(at = Time.current)
    pro_monthly_from.present? && pro_monthly_from <= at && (pro_monthly_until.nil? || pro_monthly_until > at)
  end

  # Start Pro on the monthly bill: the month's bill carries the plan from
  # today, and the subscription that sends that bill is made if it isn't
  # there yet.
  #
  # Superadmins hear when this is an upgrade: the organization wasn't paying
  # for Pro already (a canceled monthly plan still running out its month, or
  # a Pro subscription of its own, is paying). Starting twice, from the
  # success page and the webhook at once, tells them once: the row lock.
  def start_pro_on_monthly_bill!(at: Time.current)
    upgraded = false
    with_lock do
      upgraded = !paying_for_pro?(at)
      update!(pro_monthly_from: at, pro_monthly_until: nil)
    end
    StaffMeterService.ensure_staffing_subscription!(self)
    SuperadminNotices.pro_started(self, via: :monthly_bill) if upgraded
  end

  # Paying CocoScout for Pro, one way or the other (a comp is not paying).
  def paying_for_pro?(at = Time.current)
    pro_on_monthly_bill?(at) || subscription_status.in?(SubscriptionSyncService::ACCESS_STATUSES)
  end

  # Cancel it: Pro lasts to the end of the month, which the last bill carries.
  def cancel_pro_on_monthly_bill!(at: Time.current)
    update!(pro_monthly_until: at.end_of_month)
  end

  # True when the org's Pro access comes from a comp rather than a paid Stripe subscription.
  def comped?
    comped_indefinitely? || (comped_until.present? && comped_until.future?)
  end

  # Whether the monthly usage charges ($5 per staff member and $3 per
  # everyone else paid, bank debits and withdrawals beyond the free ones) are
  # billed. Usage rides Pro, so a free or lapsed org is
  # never metered, and a superadmin can comp usage on its own: an org can be
  # comped on the plan and still pay for usage, or the other way round.
  def bills_usage?
    on_paid_plan? && !comped_usage?
  end

  # Whether a month's usage is billed: Pro at some point in that month and
  # usage not comped. A comp that ended on December 31 still bills
  # December's usage on the January 1 bill.
  def bills_usage_in?(month)
    return false if comped_usage?

    first = month.to_date.beginning_of_month.in_time_zone
    last = first.end_of_month
    comped_indefinitely? || (comped_until.present? && comped_until >= first) ||
      (pro_monthly_from.present? && pro_monthly_from <= last && (pro_monthly_until.nil? || pro_monthly_until >= first)) ||
      subscription_status.in?(%w[active trialing past_due]) || (subscription_canceled_at.present? && subscription_canceled_at >= first)
  end

  # Ticketing is enabled: the organization has it and its box office is on.
  # What a contract goes by when it offers "On CocoScout" (Tim, 2026-11-30:
  # a contract never switches the box office on by itself).
  def ticketing_enabled?
    feature_available?(:ticketing) && ticketing_profile&.enabled? == true
  end

  # Where a withdrawal from the CocoScout balance is sent: the
  # organization's own connected bank account when it has one, and
  # otherwise the bank account its owner already has for their own pay
  # (Tim, 2026-12-08: "use the same one that I already have", so someone
  # whose organization is just them isn't set up, and paid for, twice).
  # Nil when neither is connected.
  def withdrawal_account
    return self if can_receive_payouts?

    person = owner&.person
    person if person&.can_receive_payouts?
  end

  # Whether a given feature (symbol from PAID_FEATURES, or any free feature) is
  # available to this org. Free features and courses are always available.
  def feature_available?(feature)
    return true unless feature.to_sym.in?(PAID_FEATURES)

    on_paid_plan?
  end

  # Non-canceled shows/events for the calendar month containing +date+.
  # A date that follows another organization's contract isn't one of them:
  # that organization scheduled it, and the Producer plan's allowance is for
  # what this organization schedules itself (Dan Feltey's ten contract dates
  # in January left him nothing of his own until June; audit, 2026-12-04).
  def events_in_month(date = Time.current)
    Show.where(production: productions)
        .where(date_and_time: date.beginning_of_month..date.end_of_month)
        .where(canceled: false, linked_show_id: nil)
  end

  # True when a free org has already used its monthly event allowance for the
  # calendar month containing +date+. Paid orgs are never at the limit.
  def at_event_limit?(date = Time.current)
    return false if on_paid_plan?

    events_in_month(date).count >= FREE_MONTHLY_EVENT_LIMIT
  end

  # === Payout balances (derived from the ledger; never cached) ===

  # What this organization currently owes +payee+ (a Person/Contractor),
  # in cents. Positive means we owe them; zero/negative means settled.
  def payout_balance_cents_for(payee, category: nil)
    payout_ledger_entries.for_payee(payee).for_category(category).sum(:amount_cents)
  end

  # Every payee this org has a non-zero balance with, as a Hash keyed by
  # [payee_type, payee_id] => balance_cents. One grouped query, no N+1.
  def payout_balances_by_payee
    payout_ledger_entries
      .group(:payee_type, :payee_id)
      .sum(:amount_cents)
      .reject { |_key, cents| cents.zero? }
  end

  # Active, schedulable productions that count toward the Producer plan limit
  # (courses and archived productions are excluded).
  # A production that came from another organization's contract doesn't
  # count (Tim, 2026-11-30): the one production is for what the
  # organization starts itself, as the contract's dates already arrive past
  # the monthly limit.
  def productions_counting_toward_limit
    productions.active.schedulable
               .where.not(id: ContractConnection.connected.where(linked_organization_id: id).select(:linked_production_id))
  end

  # The active productions here that came from another organization's
  # contract, which the plan's limits leave out (Billing's From contracts
  # box; Tim, 2026-12-06): how many hold a course's sessions
  # (CoursesWithYou), how many are any other production, and how many
  # organizations wrote those contracts.
  def from_contracts_counts
    rows = ContractConnection.connected.where(linked_organization_id: id)
                             .where(linked_production_id: productions.active.select(:id))
                             .pluck(:linked_production_id, :contract_id, :organization_id)
    course_contracts = CourseOffering.where(contract_id: rows.map(&:second)).distinct.pluck(:contract_id).to_set
    course_rows, production_rows = rows.partition { |_production_id, contract_id, _organization_id| course_contracts.include?(contract_id) }
    production_ids = production_rows.map(&:first).uniq
    { productions: production_ids.size, courses: (course_rows.map(&:first).uniq - production_ids).size,
      organizations: rows.map(&:third).uniq.size }
  end

  # True when a Producer-plan org has reached its production allowance. Paid
  # orgs run unlimited productions.
  def at_production_limit?
    return false if on_paid_plan?

    productions_counting_toward_limit.count >= FREE_PRODUCTION_LIMIT
  end

  def team_size
    users.count
  end

  def member_count
    people.count
  end

  # Its one talent pool, when every production casts from the same one and
  # there is no other: a message to "the talent pool" needn't choose a
  # production first.
  def everyones_pool
    pools = talent_pools.in_use.where(id: TalentPoolMembership.select(:talent_pool_id)).limit(2).to_a
    pools.first if pools.one? && pools.first.starts_new_productions?
  end

  # The rooms a calendar colors by: every room worth naming (the rooms of a
  # location with two or more; a one-room location's events are "everything
  # else"), by location then name.
  def calendar_rooms
    @calendar_rooms ||= LocationSpace.joins(:location).where(locations: { organization_id: id, archived_at: nil })
                                     .order("locations.name, location_spaces.name").includes(location: :location_spaces).to_a
                                     .select { |room| room.location.several_rooms? }
  end

  # Course prices are shown before taxes and fees, with what is added named
  # beside them, in place of all in (Courses settings → Fees; the same
  # choice the Box office makes for tickets).
  def course_prices_before_extras? = course_price_display == "base"

  private

  def generate_invite_token
    self.invite_token = SecureRandom.urlsafe_base64(16)
  end
end
