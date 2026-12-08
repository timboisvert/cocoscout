# frozen_string_literal: true

# Where a contract lives on the contractor's side: an organization of their
# own (Tim, 2026-11-30: "when we make a contract with someone, if they
# don't already have their own organization, we should create the
# organization for them"). The organization that wrote the contract never
# decides, and nothing is matched by name: the only fact used is which
# organizations the contractor's own sign-in runs.
#
#   they run none      one is made, named from the contractor record, and
#                      the contract is connected to it (arrive!)
#   they run one,      the contract is connected to it, with no step for
#   their own          them (Tim, 2026-12-06: "I don't want them to choose
#                      ... There's no choice"); its dates are lined up with
#                      the dates they already entered (lined_up)
#   they run several,  they choose which, on the connect pages; it connects
#   or only manage     at once (ContractConnections.request!)
#   another's
#   they chose before  a later contract from the same sender goes where
#                      the last one went, and they can move it
#
# A contract sent for the contractor's signature gets its place first
# (place!), so it is read and signed in the organization; its dates arrive
# when it goes live.
#
# Called when a contract goes live, and by the pass that moves the
# contractors who were there before this (contractors:move_to_organizations).
class ContractLanding
  # Where a contract goes when there is nothing to choose: the organization
  # (nil for "make one"), the production in it (nil for "a new one") and
  # what is known about the dates already there (LinkedDates' answers), or
  # nil when the contractor chooses for themselves.
  #
  #   they run no organization              one is made
  #   they run one organization, and own    that one, whether it was made
  #   it                                    for them or was theirs before;
  #                                         the production is the one whose
  #                                         dates are the contract's (lined_up)
  #   they run several, and a contract      the organization chosen last time.
  #   from the same sender was connected    A contract for the same show goes
  #   before                                into the same production; any
  #                                         other gets a production of its own
  #   they run several, or manage one that  they choose (the connect pages)
  #   isn't theirs, and have never chosen
  #   for this sender
  #
  # With several organizations, a contract for the same show waits for the
  # contractor when that production has dates of its own, so the step that
  # keeps a date from being listed twice runs.
  Destination = Struct.new(:organization, :production, :date_answers)

  def self.destination(contract)
    user = ContractConnections.contractor_user(contract)
    return nil unless user

    theirs = ContractConnections.managed_organization_ids(user) - [ contract.organization_id ]
    return Destination.new(nil, nil, {}) if theirs.empty?

    earlier = chosen_last_time(contract, theirs)
    # The one organization they run, when it is their own. Someone who only
    # manages another's organization (they work there) still chooses: their
    # contract is never put in an employer's organization for them.
    if theirs.one? && (own = Organization.find_by(id: theirs.first, owner_id: user.id))
      same_show = earlier.linked_production if earlier && contract.production_id.present? && earlier.contract.production_id == contract.production_id
      return lined_up(contract, own, same_show: same_show)
    end
    return nil unless earlier

    production = same_show_production(contract, earlier)
    production == :choose ? nil : Destination.new(earlier.linked_organization, production, {})
  end

  # Where a contract goes in the one organization its contractor runs, with
  # no step for them. Nothing is matched by name alone when dates say more:
  #
  #   a production of theirs already has    that production. Those dates are
  #   dates at the contract's own day and   the same shows: theirs carry on,
  #   time                                  following the contract. With
  #                                         several such productions, the
  #                                         one with the most; a tie waits
  #                                         for the contractor (nil)
  #   none does, and one is the same show   that production; the contract's
  #   (an earlier contract's, or the same   dates are added to it
  #   name)
  #   otherwise                             a production of its own
  #
  # A date of theirs on the same night at another time is never merged for
  # them: the contract's date arrives beside it, and the pair is kept as a
  # question (LinkedDates.open_questions asks about the ones still to come).
  # Carded, RPG-13, and BABS Comedy Club each had the contract's dates in a
  # production of their own; DK had made "Chicago's Workshop Mic" by hand
  # for the nights "Chicago's Workshop Open Mic" books.
  def self.lined_up(contract, organization, same_show: nil)
    name = (contract.production&.name || contract.production_name).to_s.strip
    compared = organization.productions.order(:id).to_h { |production| [ production, LinkedDates.compare(contract, production) ] }
    most = compared.values.map { |comparison| comparison.matches.size }.max.to_i
    same_show = nil unless same_show && compared.key?(same_show)
    same_show ||= compared.keys.detect { |production| production.name.to_s.casecmp?(name) } if name.present?

    production = if most.positive?
      top = compared.select { |_production, comparison| comparison.matches.size == most }.keys
      top.one? ? top.first : top.detect { |candidate| candidate == same_show }
    else
      same_show
    end
    return nil if most.positive? && production.nil?

    Destination.new(organization, production, production ? known_answers(contract, production) : {})
  end

  # What is known without asking about a production's own dates: one at a
  # contract date's own day and time is the same show; one on the same
  # night at another time is left as a question.
  def self.known_answers(contract, production)
    pairs = LinkedDates.compare(contract, production).matches.to_h { |contract_show, show| [ contract_show.id.to_s, show.id ] }
    LinkedDates.answers_from(contract, production, pair: pairs)
  end

  # The connection of the last contract from the same sender, with the same
  # contractor, that is connected to an organization they still run.
  def self.chosen_last_time(contract, managed_ids)
    return nil if managed_ids.empty? || contract.contractor_id.nil?

    ContractConnection.connected.where(organization_id: contract.organization_id, linked_organization_id: managed_ids)
                      .where.not(contract_id: contract.id)
                      .where(contract_id: Contract.where(contractor_id: contract.contractor_id).select(:id))
                      .includes(:linked_organization, :linked_production, :contract).order(answered_at: :desc, id: :desc).first
  end

  # The production the earlier contract's dates are in, when this contract
  # is for the same show; nil for a production of its own; :choose when the
  # same show's production has dates of its own to line up.
  def self.same_show_production(contract, earlier)
    production = earlier.linked_production
    return nil unless production && contract.production_id.present? && earlier.contract.production_id == contract.production_id

    LinkedDates.compare(contract, production).nothing_to_check? ? production : :choose
  end

  # The contract arrives by itself when there is nothing to choose
  # (destination) and it is live and not connected. Returns the connection,
  # or nil when it didn't land. Nobody is notified. organization_name names
  # an organization made here differently from the contractor record (the
  # pass that moves existing contractors: "Dan Feltey Productions").
  def self.arrive!(contract, organization_name: nil)
    placed = contract.connections.placed.first
    if placed && contract.status_active?
      # Its place was given while it was out for signature; its dates are
      # lined up now, against what the production holds today.
      placed.update!(date_answers: known_answers(contract, placed.linked_production)) if placed.linked_production
      return ContractConnections.connect!(placed)
    end

    user = ContractConnections.contractor_user(contract)
    return nil unless user.present? && contract.status_active? && contract.connections.live.none?

    to = destination(contract) or return nil
    ContractConnection.transaction do
      organization = to.organization || make_organization!(contract, user, name: organization_name)
      ContractConnections.request!(contract: contract, user: user, organization: organization, production: to.production,
                                   new_production_name: contract.production&.name || contract.production_name,
                                   date_answers: to.date_answers || {})
    end
  end

  # The contract is out for the contractor's signature and isn't live yet:
  # when there is nothing to choose, it gets its place now (an organization
  # is made here if this is their first), with no notice, so the card that
  # says "Review & sign" is in the organization. Its dates stay where they
  # are until it goes live (arrive!).
  def self.place!(contract)
    user = ContractConnections.contractor_user(contract)
    return nil unless user.present? && contract.signing_out_for_signature? && !contract.status_active? && contract.connections.live.none?

    to = destination(contract) or return nil
    ContractConnection.transaction do
      organization = to.organization || make_organization!(contract, user)
      ContractConnections.place!(contract: contract, user: user, organization: organization, production: to.production,
                                 new_production_name: contract.production&.name || contract.production_name)
    end
  end

  # The organization, on the Producer plan, owned by the contractor. Its
  # name is the contractor record's (contractors.name), which the
  # contractor can change. It is made quietly: no new-organization notice.
  def self.make_organization!(contract, user, name: nil)
    name = name.presence || contract.contractor&.name.presence || contract.contractor_name
    organization = Organization.create!(name: name, owner: user, made_for_contractor_at: Time.current)
    OrganizationRole.create!(user: user, organization: organization, company_role: "manager")
    person = contract.contractor&.person
    organization.people << person if person && !organization.people.include?(person)
    organization
  end

  # A live contract of theirs that lives nowhere yet and that they've never
  # been asked about, when they run an organization it could go in. Their
  # next sign-in opens the connect pages for it, once (Tim, 2026-11-30: the
  # contractors who already ran an organization are "asked at their next
  # sign-in"). connect_offered_at marks that they've been asked, as the
  # offer notification does for a contract that goes live later.
  def self.unplaced_contract_for(user)
    return nil unless user

    Contract.where(status: "active", connect_offered_at: nil, connect_offer_dismissed_at: nil)
            .joins(:contractor).where(contractors: { person_id: user.people.select(:id) })
            .where.not(id: ContractConnection.live.select(:contract_id))
            .order(:created_at).detect { |contract| ContractConnections.can_request?(user, contract) }
  end

  # Every live contract of theirs that lives nowhere and could go in an
  # organization they run, oldest first: what the one-page prompt lists
  # (My::ContractPlacementsController).
  def self.unplaced_contracts_for(user)
    return [] unless user

    Contract.where(status: "active").joins(:contractor).where(contractors: { person_id: user.people.select(:id) })
            .where.not(id: ContractConnection.live.select(:contract_id))
            .includes(:organization, :production).order(:created_at)
            .select { |contract| ContractConnections.can_request?(user, contract) }
  end

  # Where a contract would go in an organization of theirs, with nothing to
  # choose: their production of the same name when its own dates don't meet
  # the contract's, otherwise a new production named for the show.
  # needs_choosing when a production of theirs has dates of its own to line
  # up with the contract's: the one of the same name, or any other whose
  # dates fall on the contract's (DK made "Chicago's Workshop Mic" by hand
  # for the nights "Chicago's Workshop Open Mic" books). The connect steps
  # line them up, so that no date is listed twice.
  Placement = Struct.new(:contract, :production, :new_name, :needs_choosing)

  def self.placement(contract, organization)
    name = (contract.production&.name || contract.production_name).to_s.strip
    productions = organization.productions.order(:id).to_a
    same = productions.detect { |production| production.name.to_s.casecmp?(name) } if name.present?
    return Placement.new(contract, same, nil, !LinkedDates.compare(contract, same).nothing_to_check?) if same

    meets = productions.detect do |production|
      comparison = LinkedDates.compare(contract, production)
      comparison.matches.any? || comparison.questions.any?
    end
    return Placement.new(contract, meets, nil, true) if meets

    Placement.new(contract, nil, name.presence || "#{contract.organization.name} dates", false)
  end

  # The people the contractor added to the contract become viewers of the
  # production its dates are in (Tim, 2026-11-30: "Viewers in the
  # contractor's organization"), so they read the contract and see its
  # dates there, not on My. Someone with no sign-in can't be one yet. Run
  # when a contract connects, when a person is added to one, and by the
  # pass that moved the existing contractors. Only adds. Returns how many.
  def self.add_viewers!(contract)
    connection = contract.connections.connected.includes(:linked_production).first
    production = connection&.linked_production
    return 0 unless production

    added = 0
    ContractPerson.where(contract_id: contract.id).includes(person: :user).find_each do |contract_person|
      user = contract_person.person&.user
      next if user.nil? || production.organization.manageable_by?(user)
      next if ProductionPermission.exists?(user: user, production: production)

      OrganizationRole.find_or_create_by!(user: user, organization: production.organization) { |role| role.company_role = "member" }
      ProductionPermission.create!(user: user, production: production, role: "viewer")
      added += 1
    end
    added
  end

  # The organizations where this person can read a contract that lives
  # there: the ones they run, and the ones they were made a viewer in as a
  # person on a contract (add_viewers!).
  def self.readable_organization_ids(user)
    return [] unless user

    ContractConnections.managed_organization_ids(user) | OrganizationRole.where(user_id: user.id).pluck(:organization_id)
  end

  # Where each contract this person would see has its card: an organization
  # of theirs, in production mode (Tim, 2026-11-30: "Nothing of the contract
  # stays on My"; 2026-12-04: "we were getting rid of My Contracts since
  # they'll have Contracts in Production Mode now"). { contract_id =>
  # organization_id, or nil }:
  #
  #   - a contract that lives in an organization they can open (they run it,
  #     or they are a viewer there as a person on the contract): there;
  #   - the contractor's own contract that lives nowhere (waiting to be
  #     placed, or finished before contracts had homes): the organization
  #     their last contract from the same sender is in, else the one made
  #     for them, else the first they run;
  #   - nil for a person added to a contract its contractor hasn't placed,
  #     and for someone who runs no organization: the one case My Contracts
  #     is still for.
  def self.homes_for(user)
    return {} unless user

    contracts = Contract.visible_to(user).where("contracts.status != 'draft' OR contracts.signing_state = 'out_for_signature'")
                        .order(created_at: :desc).to_a
    return {} if contracts.empty?

    managed = ContractConnections.managed_organization_ids(user)
    living = ContractConnection.where(contract_id: contracts.map(&:id), linked_organization_id: readable_organization_ids(user),
                                      status: %w[connected placed]).order(:created_at).pluck(:contract_id, :linked_organization_id).to_h
    people_ids = user.people.pluck(:id)
    contracts.to_h do |contract|
      home = living[contract.id]
      if home.nil? && contract.payee_among?(people_ids)
        theirs = managed - [ contract.organization_id ]
        home = chosen_last_time(contract, theirs)&.linked_organization_id || theirs.min
      end
      [ contract.id, home ]
    end
  end

  # The contracts of theirs that live in an organization they can open:
  # their dates are there, not on My Shows & Events.
  def self.contract_ids_off_my(user)
    return [] unless user

    readable = readable_organization_ids(user)
    return [] if readable.empty?

    ContractConnection.where(contract_id: Contract.visible_to(user).select(:id), linked_organization_id: readable, status: %w[connected placed])
                      .pluck(:contract_id).uniq
  end

  # Their own contracts that live nowhere and have their card in this
  # organization (homes_for): the ones to place, and the finished ones.
  def self.homeless_contract_ids_in(user, organization)
    return [] unless user && organization

    living = ContractConnection.where(status: %w[connected placed]).select(:contract_id)
    here = homes_for(user).select { |_id, home| home == organization.id }.keys
    here.empty? ? [] : Contract.where(id: here).where.not(id: living).pluck(:id)
  end

  # The organization to open in place of My Contracts: every contract this
  # person would see has its card in an organization of theirs (homes_for).
  # Returns the one with their newest contract, or nil while any contract
  # of theirs has no organization to be in.
  def self.home_for(user)
    homes = homes_for(user)
    return nil if homes.empty? || homes.values.any?(&:nil?)

    Organization.find_by(id: homes.values.first)
  end

  # The organization made for this person that they haven't opened yet:
  # their next sign-in opens its first-visit page, once (Tim, 2026-11-30:
  # "They'll see it when they log in next").
  def self.unopened_organization_for(user)
    return nil unless user

    Organization.where(owner_id: user.id, first_opened_at: nil).where.not(made_for_contractor_at: nil).order(:made_for_contractor_at).first
  end
end
