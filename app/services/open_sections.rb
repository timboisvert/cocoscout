# frozen_string_literal: true

# Every section opens on every plan (Tim, 2026-11-30: "turn off all the
# current Pro locks"). The plan decides only whether an organization can
# start things in a section; what other organizations have with it (the
# tickets they sell for it, the contracts they wrote with it, what those
# pay, the followers they share) shows on any plan.
#
# This is the one place that says what reaches an organization from others,
# section by section, and the words each section's page uses when nothing
# has. Manage::PaidFeatureGate asks it where to send someone, and the side
# list (NavigationHelper) asks it which sections have something in them.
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
      title: "Want to sell your own tickets?",
      body: "With Pro you get your own box office: a ticket page and checkout, for 50¢ per paid ticket, and you work the door with your phone."
    },
    mailing_lists: {
      intro: "When another organization sells tickets for your shows, buyers can choose to follow you. Those followers appear here.",
      empty_title: "Nobody has shared followers with you yet",
      empty_body: "When an organization on CocoScout sells your tickets under a contract, the buyers who choose to follow you will be listed here, and you can download them.",
      title: "Want to email your followers yourself?",
      body: "With Pro these followers join a mailing list of your own. Email them in your own look, and see the tickets each email sold."
    },
    contracts: {
      intro: "The contracts other organizations write with you appear here, to read and sign.",
      empty_title: "No organization has sent you a contract yet",
      empty_body: "When a venue or presenter on CocoScout books your show, its contract arrives here. Once you sign, its dates are added to your production.",
      title: "Want to write your own contracts?",
      body: "With Pro you can book your own acts and venues in writing: the dates, how the money works, and signatures."
    },
    money: {
      intro: "What other organizations pay you under their contracts appears here, date by date.",
      empty_title: "No contract pays you yet",
      empty_body: "When an organization on CocoScout books your show, what each date pays and where each payment stands will be listed here.",
      title: "Want to track your own money and pay your people?",
      body: "With Pro each show gets financials, and you pay your performers straight to their banks."
    },
    reports: {
      intro: "Reports turns what happens across your organization into answers: what brings in money, who performs most, and where your programming is headed.",
      title: "Want reports on everything you run?",
      body: "With Pro, Reports covers your shows: income by production, payouts, and who performs most."
    },
    staffing: {
      intro: "Staffing is where an organization schedules and pays its own staff: box office, bar, technicians, and house managers.",
      title: "Want to schedule and pay your own staff?",
      body: "With Pro you collect availability, build shifts, and pay staff straight to their banks, for $5 per staff member per month, only in the months they work."
    }
  }.freeze

  # Does anything reach this organization from another one in this section?
  # Everything arrives through a connected contract (ContractConnection).
  def self.from_others?(organization, feature)
    return false unless organization

    case feature.to_sym
    when :ticketing then TicketingDashboard.new(organization).sold_elsewhere_productions.any?
    when :mailing_lists then SharedFollowers.lists_for_organization(organization).exists?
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

  # Whether a section belongs in the side list's main part: the organization
  # can start things there (Pro), or something has reached it from others.
  # Everything else sits under "More tools" (Tim, 2026-11-30).
  def self.in_main_list?(organization, feature)
    return false unless organization

    organization.feature_available?(feature) || from_others?(organization, feature)
  end

  # The words for a section's page and callout. A section with no entry of
  # its own (a tool such as the casting table) takes them from the upgrade
  # modal's copy.
  def self.copy_for(feature)
    details = Manage::PaidFeatureGate::FEATURE_DETAILS[feature.to_sym] || {}
    name = details[:name] || feature.to_s.humanize
    defaults = { intro: details[:subhead], title: "Want #{name}?", body: details[:outcome] }
    defaults.merge(COPY[feature.to_sym] || {}).merge(name: name)
  end
end
