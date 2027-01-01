# frozen_string_literal: true

# What a person can get to in an organization, module by module: none, view
# or manage (Books V1.3, plan §9.11). Owners and managers have everything.
# Anyone else on the team (company_role "viewer") is read by their grants,
# which a template fills in: Bookkeeper, Accountant, Box office, Show
# scheduler, Education manager, Marketing. A viewer with no grants keeps
# the old meaning: the free modules to read, no Pro modules.
#
#   OrganizationAccess.level(user, organization, :books)   # => "manage"
#   OrganizationAccess.allows?(user, organization, :payouts, :view)
#
# A person holds one or more roles (ROLES: Box office, Marketing, ...) and
# gets the most any of them gives; the grid that results is what's stored,
# so it can also be changed by hand, line by line.
#
# Every page under Manage follows this: its controller belongs to a section
# (MODULE_BY_CONTROLLER) or is named in UNSECTIONED with the reason, and
# spec/models/organization_access_spec.rb fails on a controller in neither.
#
# Productions keep their production team managers (ProductionPermission):
# where a role doesn't give a section, someone on a production's own team
# keeps what that team gives them there. "productions" here is the Home
# page, the productions list and a production's own page, which everyone
# on the team can at least read.
class OrganizationAccess
  LEVELS = %w[none view manage].freeze
  LEVEL_RANK = { "none" => 0, "view" => 1, "manage" => 2 }.freeze

  # key, label, note, feature (nil for a free module), money (true for a
  # Money sub-module, shown indented under Money).
  MODULES = [
    { key: "productions", label: "Home and productions", note: "always at least view" },
    { key: "shows", label: "Shows and events" },
    { key: "casting", label: "Casting" },
    { key: "signups", label: "Sign-ups" },
    { key: "courses", label: "Courses" },
    { key: "documents", label: "Documents" },
    { key: "contacts", label: "Contacts" },
    { key: "ticketing", label: "Ticketing", feature: :ticketing },
    { key: "door", label: "Working the door", feature: :ticketing },
    { key: "donations", label: "Donations", feature: :ticketing, note: "with a nonprofit's campaigns, year-end letters, and funds" },
    { key: "mailing_lists", label: "Newsletters", feature: :mailing_lists },
    { key: "staffing", label: "Staffing", feature: :staffing, note: "hours and schedules" },
    { key: "contracts", label: "Contracts", feature: :contracts },
    { key: "reports", label: "Reports", feature: :reports, note: "every section's reports but the buyers list" },
    { key: "settle_up", label: "Settle up and Financials", feature: :money, money: true },
    { key: "payouts", label: "Payout runs", feature: :money, money: true, note: "view means review, not send" },
    { key: "bills_invoices", label: "Bills and invoices", feature: :money, money: true },
    { key: "books", label: "Books", feature: :money, money: true },
    { key: "money_settings", label: "Money settings", feature: :money, money: true }
  ].freeze
  MODULE_KEYS = MODULES.map { |m| m[:key] }.freeze
  MONEY_MODULES = MODULES.select { |m| m[:money] }.map { |m| m[:key] }.freeze
  FREE_MODULES = MODULES.reject { |m| m[:feature] }.map { |m| m[:key] }.freeze

  # Templates fill the grid; the grants are what's stored, so a template is
  # a starting point, not a role to maintain. "manager" is company_role
  # manager (everything); "custom" is any grid.
  TEMPLATES = {
    "manager" => { label: "Manager", blurb: "Everything, including people, billing, and the organization's settings." },
    # The two a nonprofit has (1.6; NONPROFIT_ROLES): offered only to one.
    "board_member" => { label: "Board member", blurb: "Books statements, funds, reports, and the board packet, all read-only. Nothing to change, and no one's pay.",
                        grants: { "productions" => "view", "donations" => "view", "reports" => "view", "books" => "view" } },
    "fundraising" => { label: "Fundraising", blurb: "Donations, campaigns, and year-end letters. Funds and Contacts to read.",
                       grants: { "productions" => "view", "contacts" => "view", "donations" => "manage" } },
    "bookkeeper" => { label: "Bookkeeper", blurb: "All of Money: settling up, recording, bills, invoices, and Books. Payout runs to review but not send. Staffing hours and Contracts to read.",
                      grants: { "productions" => "view", "shows" => "view", "contacts" => "view", "staffing" => "view", "contracts" => "view", "reports" => "view", "donations" => "manage",
                                "settle_up" => "manage", "payouts" => "view", "bills_invoices" => "manage", "books" => "manage", "money_settings" => "view" } },
    "accountant" => { label: "Accountant", blurb: "All of Money to read and download. Changes nothing.",
                      grants: { "productions" => "view", "reports" => "view", "donations" => "view", "settle_up" => "view", "payouts" => "view", "bills_invoices" => "view", "books" => "view", "money_settings" => "view" } },
    "box_office" => { label: "Box office", blurb: "Ticketing, orders, comps, and working the door. Shows and Contacts to read.",
                      grants: { "productions" => "view", "shows" => "view", "contacts" => "view", "ticketing" => "manage", "door" => "manage", "donations" => "manage" } },
    "show_scheduler" => { label: "Show scheduler", blurb: "Productions, Shows and events, Casting, and Contracts. Settle up to read.",
                          grants: { "productions" => "manage", "shows" => "manage", "casting" => "manage", "contacts" => "view", "contracts" => "manage", "settle_up" => "view" } },
    "education_manager" => { label: "Education manager", blurb: "Courses and their contracts, and Sign-ups. Course money to read.",
                             grants: { "productions" => "view", "courses" => "manage", "signups" => "manage", "contacts" => "view", "contracts" => "view", "settle_up" => "view" } },
    "marketing" => { label: "Marketing", blurb: "Newsletters, followers, and Documents. Shows and Contacts to read.",
                     grants: { "productions" => "view", "shows" => "view", "documents" => "manage", "contacts" => "view", "mailing_lists" => "manage" } },
    "custom" => { label: "Custom", blurb: "Each section set by hand." }
  }.freeze

  # The roles a person can hold: every template but the two that aren't a
  # set of sections (a manager has everything; custom is any grid).
  ROLE_KEYS = (TEMPLATES.keys - %w[manager custom]).freeze
  # The roles only a nonprofit is offered (NonprofitStatus).
  NONPROFIT_ROLES = %w[board_member fundraising].freeze

  # The roles this organization can give: a nonprofit's two only to a nonprofit.
  def self.role_keys_for(organization)
    organization&.nonprofit_status&.nonprofit? ? ROLE_KEYS : ROLE_KEYS - NONPROFIT_ROLES
  end

  # Only real roles, each once, in the order they're listed.
  def self.normalize_roles(roles)
    asked = Array(roles).map(&:to_s)
    ROLE_KEYS.select { |key| asked.include?(key) }
  end

  # The grid a set of roles gives: each section at the most any of the
  # roles gives it. No roles is the empty grid (Home and productions to
  # view).
  def self.grants_for_roles(roles)
    normalize_roles(roles).map { |role| grants_for_template(role) }.reduce(grants_for_template("custom")) do |grid, grants|
      grid.merge(grants) { |_key, a, b| LEVEL_RANK[a] >= LEVEL_RANK[b] ? a : b }
    end
  end

  def self.role_labels(roles)
    normalize_roles(roles).map { |role| TEMPLATES.dig(role, :label) }
  end

  # The full grid a template gives: every module, none unless the template
  # says otherwise, Home and productions never below view.
  def self.grants_for_template(template)
    base = MODULE_KEYS.index_with { "none" }
    base["productions"] = "view"
    base.merge((TEMPLATES.dig(template, :grants) || {}).slice(*MODULE_KEYS))
  end

  # Grants typed in by hand, tidied: only real modules and levels, Home and
  # productions never below view.
  def self.normalize(grants)
    out = (grants || {}).to_h.transform_keys(&:to_s).slice(*MODULE_KEYS).transform_values { |v| LEVELS.include?(v.to_s) ? v.to_s : "none" }
    out["productions"] = "view" if out["productions"].nil? || out["productions"] == "none"
    out
  end

  # Every section with its level, "none" where the grants say nothing.
  def self.full_grid(grants)
    normalized = normalize(grants)
    MODULE_KEYS.index_with { |key| normalized[key] || "none" }
  end

  # What a viewer with no role reads: the free sections to view, nothing Pro.
  def self.viewer_grid
    MODULE_KEYS.index_with { |key| FREE_MODULES.include?(key) ? "view" : "none" }
  end

  def self.level(user, organization, module_key)
    return "none" if user.nil? || organization.nil?
    return "manage" if user.superadmin? || organization.owned_by?(user)

    role = role_for(user, organization)
    return "none" if role.nil?
    return "manage" if role.company_role == "manager"
    return "none" unless role.company_role == "viewer"

    key = module_key.to_s
    if role.module_grants.present?
      role.module_grants[key] || (key == "donations" ? donations_before_its_section(role.module_grants) : nil) || (key == "productions" ? "view" : "none")
    else
      # A viewer without grants: today's meaning. The free modules to read,
      # nothing Pro.
      FREE_MODULES.include?(key) ? "view" : "none"
    end
  end

  # True when this person's access is read from a grid: a viewer with
  # grants. Owners, managers, superadmins and old-style viewers aren't, and
  # the gate keeps today's rules for them.
  def self.governed?(user, organization)
    return false if user.nil? || organization.nil? || user.superadmin? || organization.owned_by?(user)

    role = role_for(user, organization)
    role.present? && role.company_role == "viewer" && role.module_grants.present?
  end

  def self.allows?(user, organization, module_key, level = :view)
    LEVEL_RANK[self.level(user, organization, module_key)] >= LEVEL_RANK[level.to_s]
  end

  # True when it's a role that gives this person the section: never for an
  # owner, a manager or a superadmin, who have it by other rules. For the
  # places that ask "is this one of the organization's managers?" and should
  # also say yes to a role.
  def self.role_gives?(user, organization, module_key, level = :view)
    governed?(user, organization) && allows?(user, organization, module_key, level)
  end

  # True when a role gives this person something to manage, whatever it is:
  # for what every section's managers share (the person search).
  def self.role_manages_anything?(user, organization)
    governed?(user, organization) && MODULE_KEYS.any? { |key| level(user, organization, key) == "manage" }
  end

  # The Money hub and nav item: anyone with any part of Money.
  def self.money_level(user, organization)
    MONEY_MODULES.map { |m| level(user, organization, m) }.max_by { |l| LEVEL_RANK[l] } || "none"
  end

  # Donations was part of Ticketing until 1.6. A grid kept before then has
  # no line for it: whoever has Ticketing has Donations the same way.
  def self.donations_before_its_section(grants) = grants["ticketing"]
  private_class_method :donations_before_its_section

  def self.role_for(user, organization)
    if user.organization_roles.loaded?
      user.organization_roles.detect { |r| r.organization_id == organization.id }
    else
      user.organization_roles.find_by(organization_id: organization.id)
    end
  end
  private_class_method :role_for

  # Which section a manage controller belongs to, for the gate and the nav.
  # Money is split by sub-module; "manage/money" is the hub, which any Money
  # grant opens, and everything under manage/staffing is Staffing (both in
  # module_for_controller). A controller that belongs to no section is named
  # in UNSECTIONED.
  MODULE_BY_CONTROLLER = {
    "manage/productions" => "productions", "manage/production_wizard" => "productions",
    "manage/shows" => "shows", "manage/vacancies" => "shows", "manage/vacancy_invitations" => "shows", "manage/show_wizard" => "shows",
    "manage/show_changes" => "shows", "manage/date_changes" => "shows", "manage/locations" => "shows", "manage/location_spaces" => "shows",
    "manage/show_assets" => "shows", "manage/visual_assets" => "shows",
    # A location's and a room's accessibility (1.5): with the locations they describe.
    "manage/access_profiles" => "shows",
    "manage/casting" => "casting", "manage/casting_availability" => "casting", "manage/roles" => "casting", "manage/talent_pools" => "casting",
    "manage/cast_from" => "casting", "manage/casting_labels" => "casting",
    "manage/casting_tables" => "casting", "manage/casting_settings" => "casting",
    "manage/casting_setup" => "casting", "manage/run_casts" => "casting", "manage/date_orders" => "casting", "manage/date_casting_settings" => "casting", "manage/lineups" => "casting", "manage/casting_choices" => "casting", "manage/saved_lineups" => "casting",
    "manage/signups" => "signups", "manage/sign_up_forms" => "signups", "manage/auditions" => "signups",
    "manage/audition_people" => "signups", "manage/audition_sessions" => "signups", "manage/audition_forms" => "signups",
    "manage/audition_settings" => "signups", "manage/audition_notify" => "signups", "manage/audition_old_addresses" => "signups",
    "manage/sign_up_form_settings" => "signups", "manage/sign_up_people" => "signups",
    "manage/course_offerings" => "courses", "manage/course_starts" => "courses", "manage/course_settings" => "courses",
    "manage/course_setups" => "courses", "manage/course_instructors" => "courses", "manage/course_approvals" => "courses", "manage/session_instructors" => "courses", "manage/course_sessions" => "courses", "manage/course_waitlists" => "courses", "manage/course_price_periods" => "courses", "manage/course_payment_plans" => "courses",
    "manage/course_money" => "courses", "manage/course_offering_payouts" => "courses", "manage/course_payout_runs" => "courses",
    "manage/org_documents" => "documents", "manage/documents" => "documents",
    "manage/directory" => "contacts", "manage/people" => "contacts", "manage/questionnaires" => "contacts",
    "manage/ticketing" => "ticketing", "manage/ticketing_settings" => "ticketing", "manage/ticket_listings" => "ticketing",
    "manage/production_ticketings" => "ticketing", "manage/ticket_orders" => "ticketing", "manage/patrons" => "ticketing", "manage/ticket_comps" => "ticketing", "manage/ticket_taxes" => "ticketing",
    "manage/ticket_passes" => "ticketing", "manage/ticket_seasons" => "ticketing", "manage/ticket_programs" => "ticketing", "manage/ticket_group_sales" => "ticketing", "manage/ticket_products" => "ticketing",
    "manage/ticket_sales_viewers" => "ticketing", "manage/short_links" => "ticketing", "manage/ticket_gift_certificates" => "ticketing",
    "manage/ticket_gift_certificate_batches" => "ticketing", "manage/ticket_transfers" => "ticketing", "manage/donation_thank_yous" => "donations",
    "manage/ticket_waitlists" => "ticketing", "manage/ticket_group_bookings" => "ticketing",
    "manage/ticket_door_actions" => "ticketing",
    "manage/seat_charts" => "ticketing", "manage/ticket_seat_maps" => "ticketing", "manage/ticket_memberships" => "ticketing", "manage/ticket_plans" => "ticketing", "manage/ticket_membership_perks" => "ticketing",
    "manage/ticket_sets" => "ticketing",
    # Donations, a section of its own since 1.6, with a nonprofit's funds:
    # a fund is read with donations, and changed only by who changes Books.
    "manage/ticket_donations" => "donations", "manage/donation_campaigns" => "donations", "manage/donation_letters" => "donations",
    "manage/funds" => "donations",
    "manage/comp_requests" => "ticketing", "manage/ticket_pages" => "ticketing", "manage/tickets_answers" => "ticketing",
    "manage/mailing_lists" => "mailing_lists", "manage/mailing_list_settings" => "mailing_lists", "manage/list_followers" => "mailing_lists",
    "manage/segments" => "mailing_lists", "manage/follower_emails" => "mailing_lists", "manage/email_packs" => "mailing_lists",
    "manage/followers" => "mailing_lists", "manage/signup_pages" => "mailing_lists", "manage/follower_uploads" => "mailing_lists",
    "manage/welcome_emails" => "mailing_lists", "manage/newsletter_suggestions" => "mailing_lists",
    "manage/newsletter_templates" => "mailing_lists", "manage/shared_followers" => "mailing_lists",
    "manage/contracts" => "contracts", "manage/contract_settings" => "contracts", "manage/contract_templates" => "contracts", "manage/contract_signatures" => "contracts",
    "manage/contract_payments" => "contracts", "manage/contract_wizard" => "contracts", "manage/contract_documents" => "contracts",
    "manage/contract_appendixes" => "contracts", "manage/contractors" => "contracts",
    "manage/money_financials" => "settle_up", "manage/show_financials" => "settle_up", "manage/production_expenses" => "settle_up", "manage/settlement_days" => "settle_up",
    "manage/money_payouts" => "payouts", "manage/show_payouts" => "payouts", "manage/payout_calculations" => "payouts", "manage/payout_calculation_wizard" => "payouts",
    "manage/payout_batches" => "payouts", "manage/advances" => "payouts", "manage/bank_setup_emails" => "payouts",
    "manage/money_incoming" => "bills_invoices", "manage/bills" => "bills_invoices", "manage/invoices" => "bills_invoices",
    "manage/books" => "books", "manage/ticket_balance" => "books", "manage/money_records" => "books", "manage/bank_statements" => "books",
    "manage/books_statements" => "books", "manage/books_taxes" => "books", "manage/money_files" => "books",
    "manage/bank_rules" => "books", "manage/books_setup" => "books", "manage/bank_sort" => "books",
    "manage/taxes" => "books", "manage/tax1099s" => "books", "manage/board_packets" => "books",
    "manage/money_settings" => "money_settings"
  }.freeze

  # The manage controllers that belong to no section, and why. A role never
  # opens the first group: they stay the owner's and managers' whatever role
  # someone holds. The second group has rules of its own.
  UNSECTIONED = {
    # The owner's and managers'.
    "manage/organizations" => "the organization's own settings",
    "manage/team" => "people and what they can get to",
    "manage/team_invitations" => "invitations to the team",
    "manage/billing" => "billing and the plan",
    "manage/staffing_offers" => "moving a cast role into Staffing, which the owner and managers decide",
    "manage/api_keys" => "API keys",
    "manage/webhook_endpoints" => "webhooks",
    "manage/integrations" => "integrations",
    "manage/google_calendar" => "the Google Calendar integration",
    "manage/connections" => "contracts connected to this organization",
    "manage/asset_specs" => "Organization settings, Visual assets",
    "manage/agreement_templates" => "Organization settings, Agreements",
    "manage/house_services" => "Organization settings, Services",
    "manage/website_forms" => "Organization settings, Integrations",
    "manage/open_sections" => "starting to use a section",
    "manage/contract_income" => "what contracts pay this organization",
    # Rules of their own.
    "manage/manage" => "Home, for everyone on the team",
    "manage/select" => "choosing an organization",
    "manage/welcome" => "a contractor's first visit",
    "manage/producer_setup" => "a new producer's first run",
    "manage/messages" => "Messages, for everyone on the team",
    "manage/people_picker" => "the shared person search",
    "manage/person_invitations" => "accepting an invitation, signed out",
    "manage/production_sales" => "a production team's own view of its sales (TicketSalesAccess)",
    "manage/sold_elsewhere" => "tickets another organization sells for this one, read-only",
    "manage/contracts_with_you" => "contracts other organizations wrote with this one",
    "manage/courses_with_you" => "courses another organization runs with this one",
    "manage/ticketing_base" => "the Ticketing controllers' parent, never routed to",
    # Each report belongs to the section it reports on: whoever reads that
    # section reads its reports, and the Reports grant reads them all
    # (ReportCatalog, asked before every report).
    "manage/reports" => "every section's reports, each read by that section's readers and the Reports grant (ReportCatalog)",
    "manage/course_reports" => "Courses' reports, read by who manages Courses and the Reports grant (ReportCatalog)",
    "manage/money" => "the Money hub, which any Money grant opens"
  }.freeze

  def self.module_for_controller(controller_path)
    return "staffing" if controller_path.start_with?("manage/staffing")
    return "money" if controller_path == "manage/money"

    MODULE_BY_CONTROLLER[controller_path]
  end

  # What this person's role gives them on a page of this controller: "none",
  # "view" or "manage". Nil when a role doesn't decide it: an owner, a
  # manager, a superadmin or someone with no role (today's rules for them),
  # or a controller that belongs to no section.
  def self.role_level_for_controller(user, organization, controller_path)
    return nil unless governed?(user, organization)

    section = module_for_controller(controller_path.to_s)
    return nil if section.nil?

    section == "money" ? money_level(user, organization) : level(user, organization, section)
  end
end
