# frozen_string_literal: true

# Every section opens on every plan (Tim, 2026-11-30: "turn off all the
# current Pro locks"), and shows by use, not by plan (Tim, 2026-12-04):
#
#   - what other organizations have with this one (the tickets they sell
#     for it, the contracts they wrote with it, what those pay, the
#     followers they share) shows on any plan, and is all a section shows
#     until the organization starts using the section itself;
#   - the full section shows once it does. Only Pro can start: by pressing
#     the section's way in, or by already having its own things there. On
#     the Producer plan the way in names Pro and opens what Pro adds;
#   - a section with neither sits under "More tools" and says what it is.
#   - Newsletters has no way in: it is open in full on every plan (OPEN_TO_ALL).
#
# This is the one place that says where each section stands for an
# organization, what reaches it from others, and the words each section's
# page uses. Manage::PaidFeatureGate asks it where to send someone, and the
# side list (NavigationHelper) asks it which sections go in the main list.
#
#   - an organization that left Pro keeps its own past things, read-only,
#     with "Start Pro again" (left_pro?).
class OpenSections
  # The words on a section's page while it has nothing in it, and on its
  # callout once it does. `title` and `body` are the callout's: one question
  # and one sentence on what Pro adds there. The upgrade modal carries the
  # rest (Manage::PaidFeatureGate::FEATURE_DETAILS).
  COPY = {
    ticketing: {
      intro: "When another organization sells tickets for your shows under a contract, the sales appear here.",
      empty_title: "Nobody is selling tickets for your shows yet",
      empty_body: "When an organization on CocoScout sends you a contract and sells your tickets, each date and its sales will be listed here, with the comps you can issue.",
      title: "Want to sell tickets of your own?",
      body: "With Pro you get your own box office: a ticket page and checkout, for 50¢ per paid ticket, and you work the door with your phone."
    },
    contracts: {
      intro: "The contracts other organizations write with you appear here, to read and sign.",
      empty_title: "No organization has sent you a contract yet",
      empty_body: "When a venue or presenter on CocoScout books your show, its contract arrives here. Once you sign, its dates are added to your production.",
      title: "Want to write contracts of your own?",
      body: "With Pro you can book your own acts and venues in writing: the dates, how the money works, and signatures."
    },
    money: {
      intro: "What other organizations pay you under their contracts appears here, date by date.",
      empty_title: "No contract pays you yet",
      empty_body: "When an organization on CocoScout books your show, what each date pays and where each payment stands will be listed here.",
      title: "Want to keep books of your own and pay your people?",
      body: "With Pro each show gets financials, and you pay your performers straight to their banks."
    },
    reports: {
      intro: "Reports gathers the numbers from each part of CocoScout you use: ticket sales, course sales, revenue and payouts, contracts, and your shows and casting.",
      title: "Want reports on everything you run?",
      body: "With Pro, Reports covers each part of CocoScout you use, from ticket and course sales to revenue, payouts, and contracts."
    },
    staffing: {
      intro: "Staffing is where an organization schedules and pays its own staff: box office, bar, technicians, and house managers.",
      title: "Want to schedule and pay staff of your own?",
      body: "With Pro you collect availability, build shifts, and pay staff straight to their banks, for $5 per staff member per month, only in the months they work."
    }
  }.freeze

  # The sections that show by use (Tim, 2026-12-04, after looking as The
  # Holly Problem: "she's not doing her own staffing, well, then she
  # shouldn't be seeing all this. She should have to say I want to start
  # staffing"). The other Pro features (casting tables, agreements,
  # services) are tools inside free sections and go by the plan alone.
  SECTIONS = %i[ticketing mailing_lists staffing money contracts reports].freeze

  # The sections whose use opens Reports, with courses of the organization's
  # own (own_things?). Shows and casting have reports too, but every
  # organization has those: they don't open it alone.
  REPORTED = %i[ticketing money contracts].freeze

  SIDE_LIST_NAMES = { ticketing: "Ticketing", mailing_lists: "Newsletters", staffing: "Staffing", money: "Money",
                      contracts: "Contracts", reports: "Reports" }.freeze

  # The way into a section's full version: the words on the button a Pro
  # organization presses, and what using the section costs beyond Pro.
  # On the Producer plan the same words end "with Pro" and open what Pro
  # adds, so no button there pretends to work (Tim, 2026-12-04).
  #
  # One shape for every such line in the app (Tim, 2026-12-06, on the audit
  # of them: "Change all of those according to your audit"): the thing, then
  # "of your own", as in "Add a production of your own". What changes by
  # account is the ending and what the click does: "with Pro" off Pro, the
  # line alone as a button on Pro (the same words whether or not anything
  # is there from others), the line alone for what is on every plan.
  START = {
    ticketing: { action: "Sell tickets of your own", cost: "50¢ per paid ticket. Comps cost nothing." },
    staffing: { action: "Schedule and pay staff of your own", cost: "$5 per staff member per month, only in the months they work." },
    money: { action: "Keep books of your own and pay your people", cost: "$3 per performer per month, only in the months you pay them." },
    contracts: { action: "Write contracts of your own", cost: "Included in Pro." },
    reports: { action: "Start using Reports", cost: "Included in Pro." }
  }.freeze

  # The words of a section's way in: { action:, cost: }.
  def self.way_in(feature) = START.fetch(feature.to_sym)

  # Sections with no way in: the whole section is open to every
  # organization, on every plan, from the first visit. Newsletters is one
  # (its step 3; Tim, 2026-12-06: the plan changes only the price of an
  # email). It still sits in the side list's main part by use (in_main_list?).
  OPEN_TO_ALL = %i[mailing_lists].freeze

  # The page the side list opens for a section.
  def self.front_path(feature)
    routes = Rails.application.routes.url_helpers
    case feature.to_sym
    when :ticketing then routes.manage_ticketing_path
    when :mailing_lists then routes.manage_mailing_lists_path
    when :staffing then routes.manage_staffing_index_path
    when :money then routes.manage_money_index_path
    when :contracts then routes.manage_contracts_path
    when :reports then routes.manage_reports_path
    else routes.manage_path
    end
  end

  # Where a section stands for an organization:
  #   :full         it has started using the section (Pro), so the whole
  #                 section shows, as it always did;
  #   :from_others  only what other organizations have with it shows;
  #   :nothing      neither: the section sits under "More tools" and its
  #                 page says what it is.
  #   :read_only    it used the section on Pro and isn't on Pro now: its
  #                 own things are there to read, and nothing can be
  #                 changed or added.
  def self.state(organization, feature)
    return :full if started?(organization, feature)
    return :read_only if left_pro?(organization, feature)

    from_others?(organization, feature) ? :from_others : :nothing
  end

  # The organization isn't on Pro and has its own things in the section
  # from when it was (Tim, 2026-12-04: they stay, read-only). Asked on every
  # page of a Producer organization, for the side list, so the answer is
  # kept for an hour: off Pro nothing new can be made there, so a no stays
  # a no until the plan changes, and the plan is asked first, uncached.
  def self.left_pro?(organization, feature)
    return false unless organization

    feature = feature.to_sym
    return false unless SECTIONS.include?(feature) && !organization.feature_available?(feature)
    # A show ready for its first sale was never sold on Pro.
    return false if feature == :ticketing && FirstSetup.waiting_to_sell(organization)

    Rails.cache.fetch([ "open_sections/left_pro", organization.id, feature ], expires_in: 1.hour) { own_things?(organization, feature) }
  end

  # Has the organization started using this section? On Pro: it pressed the
  # way in, or it already has its own things there, so nobody who uses a
  # section has to press anything. Off Pro, never. A feature that isn't a
  # by-use section goes by the plan.
  def self.started?(organization, feature)
    return false unless organization

    feature = feature.to_sym
    return false unless organization.feature_available?(feature)
    return true unless SECTIONS.include?(feature)
    return true if OPEN_TO_ALL.include?(feature)
    return true if organization.started_sections.include?(feature.to_s)
    # Reports is made of the other sections' reports (ReportCatalog): it
    # opens with Ticketing, Money, or Contracts, or with courses of its own.
    return true if feature == :reports && REPORTED.any? { |reported| started?(organization, reported) }
    return false unless own_things?(organization, feature)

    remember!(organization, feature)
    true
  end

  # The organization pressed the way in. Only Pro can.
  def self.start!(organization, feature)
    feature = feature.to_sym
    return false unless SECTIONS.include?(feature) && organization.feature_available?(feature)

    remember!(organization, feature)
    true
  end

  def self.remember!(organization, feature)
    return if organization.started_sections.include?(feature.to_s)

    organization.update_columns(started_sections: organization.started_sections + [ feature.to_s ])
  end
  private_class_method :remember!

  # Does the organization have things of its own in the section, apart from
  # what others have with it? Each is one EXISTS; they stop at the first
  # that is true, and a true answer is remembered (started?).
  def self.own_things?(organization, feature)
    case feature.to_sym
    when :ticketing
      organization.ticketing_profile&.enabled? == true || organization.ticket_listings.exists?
    when :contracts
      organization.contracts.exists? || organization.contractors.exists?
    when :staffing
      organization.organization_staff_members.exists? || organization.shifts.exists? || organization.house_roles.exists?
    when :mailing_lists
      # Followers a shared list brought (SharedFollowers.sync!), or who
      # followed from the ticket page a contract gave it (TicketPageFollow),
      # aren't its own doing in this section: an email, a segment or a list
      # it made, or a follower from anywhere else is. The starter segments
      # every organization is given (SegmentStarters) aren't either.
      organization.follower_emails.exists? || organization.segments.yours.exists? ||
        organization.mailing_lists.where(kind: "group", source_list_id: nil).exists? ||
        FollowerSource.joins(:follower).where(followers: { organization_id: organization.id }).where.not(kind: %w[shared page]).exists?
    when :money
      organization.payout_batches.exists? || organization.bills.exists? || organization.invoices.exists? ||
        organization.money_records.exists? || organization.payout_schemes.exists? ||
        SettlementDay.where(organization_id: organization.id).exists? ||
        ShowFinancials.joins(show: :production).where(productions: { organization_id: organization.id }).exists?
    when :reports
      REPORTED.any? { |reported| own_things?(organization, reported) } || organization.productions.courses.exists?
    else false
    end
  end

  # Does anything reach this organization from another one in this section?
  # Everything arrives through a connected contract (ContractConnection).
  def self.from_others?(organization, feature)
    return false unless organization

    case feature.to_sym
    # Dates another organization sells, or the ticket page a connected
    # contract gives it (ContractTicketPage).
    when :ticketing then TicketingDashboard.new(organization).sold_elsewhere_productions.any? || ContractTicketPage.tickets?(organization)
    # A list another organization keeps for it, or people who followed from
    # its ticket page.
    when :mailing_lists then SharedFollowers.lists_for_organization(organization).exists? || SharedFollowers.page_followers?(organization)
    when :contracts then contracts_with(organization).exists?
    # A contract still out for signature pays nothing yet.
    when :money then contracts_with(organization).where.not(status: "draft").exists?
    else false
    end
  end

  # The contracts other organizations have written with this one: the ones
  # connected to it as the contractor's own organization.
  def self.contracts_with(organization)
    return Contract.none unless organization

    theirs = ContractConnection.where(linked_organization_id: organization.id)
    # Connected, or placed there while it is out for the contractor's
    # signature (ContractLanding.place!): a request pulled back or expired
    # isn't shown until it is sent again.
    Contract.where(id: theirs.connected.select(:contract_id))
            .or(Contract.where(id: theirs.placed.select(:contract_id), signing_state: "out_for_signature"))
  end

  # Sign-ups and Courses are on every plan, and sit in the side list's main
  # part by use as well: the organization has some of its own, or (courses)
  # another organization runs one with it under a contract (CoursesWithYou).
  def self.tool_in_use?(organization, tool)
    return false unless organization

    case tool.to_s
    when "courses"
      organization.productions.courses.exists? || CoursesWithYou.any?(organization)
    when "signups"
      SignUpForm.joins(:production).where(productions: { organization_id: organization.id }).exists? ||
        AuditionCycle.joins(:production).where(productions: { organization_id: organization.id }).exists?
    else true
    end
  end

  # Whether a section belongs in the side list's main part: the organization
  # uses it, or something has reached it from others. Everything else sits
  # under "More tools" (Tim, 2026-11-30), on Pro as well (2026-12-04).
  def self.in_main_list?(organization, feature)
    return in_use?(organization, feature) if OPEN_TO_ALL.include?(feature.to_sym)
    return true if feature.to_sym == :ticketing && FirstSetup.waiting_to_sell(organization)

    state(organization, feature) != :nothing
  end

  # A section that is open to all: does this organization use it yet? Its
  # own things there (remembered once true), or what reached it from others.
  def self.in_use?(organization, feature)
    return false unless organization
    return true if organization.started_sections.include?(feature.to_s)

    if own_things?(organization, feature)
      remember!(organization, feature.to_sym)
      return true
    end
    from_others?(organization, feature)
  end

  # The words for a section's page and callout. A section with no entry of
  # its own (a tool such as the casting table) takes them from the upgrade
  # modal's copy.
  def self.copy_for(feature)
    details = Manage::PaidFeatureGate::FEATURE_DETAILS[feature.to_sym] || {}
    name = details[:name] || feature.to_s.humanize
    # The name the side list uses, so a section's own page and its
    # read-only line say "Money" and "Newsletters" under those links, not
    # the upgrade modal's "Money & Payments".
    name = SIDE_LIST_NAMES.fetch(feature.to_sym, name)
    defaults = { intro: details[:subhead], title: "Want #{name}?", body: details[:outcome] }
    defaults.merge(COPY[feature.to_sym] || {}).merge(name: name)
  end
end
