# frozen_string_literal: true

# Connecting a contract to the contractor's own organization
# (ContractConnection). It connects when the contractor chooses where it
# goes, with nobody's approval, and it is never left unconnected after
# that: the contractor can move it to another organization they run, and
# the organization that wrote it can't disconnect it (Tim, 2026-11-30). The
# dates themselves are LinkedDates'.
class ContractConnections
  class NotAllowed < StandardError; end

  # The organizations a user runs: the ones they own, and the ones they
  # manage.
  def self.managed_organization_ids(user)
    return [] unless user

    Organization.where(owner_id: user.id).pluck(:id) | OrganizationRole.where(user_id: user.id, company_role: "manager").pluck(:organization_id)
  end

  # Where this contractor could connect the contract: an organization they
  # run, other than the one the contract is with.
  def self.organizations_for(user, contract)
    Organization.where(id: managed_organization_ids(user)).where.not(id: contract.organization_id).order(:name)
  end

  def self.contractor?(user, contract)
    user.present? && contract.present? && contract.payee_among?(user.people.pluck(:id))
  end

  # Anyone on the contract: the contractor, and the people added to it
  # (ContractPerson). They all see what the contract shares (Tim,
  # 2026-11-17: "not just the contract holder but anyone on the contract
  # team"): its dates, ticket sales, what it pays and its followers. Only
  # the contractor signs, connects and unlinks.
  def self.on_contract?(user, contract)
    user.present? && contract.present? && Contract.visible_to(user).exists?(id: contract.id)
  end

  # Only the contractor requests, on a live contract with nothing live on it
  # already, and only when they run an organization of their own. A fact
  # about them and the contract: nothing is guessed from names.
  def self.can_request?(user, contract)
    contractor?(user, contract) && contract.status_active? && contract.connections.live.none? &&
      organizations_for(user, contract).exists?
  end

  # The contractor's sign-in, when they have one: the user behind the person
  # the contract pays.
  def self.contractor_user(contract)
    contract&.contractor&.person&.user
  end

  # Whether there's still something to connect: a date on the contract that
  # hasn't happened. Nobody is offered a connection for a run that's over.
  def self.dates_ahead?(contract)
    LinkedDates.contract_shows(contract).where(canceled: false).where("shows.date_and_time > ?", Time.current).exists?
  end

  # The connected contracts whose dates are in this production of the
  # contractor's, oldest first.
  def self.followed_in(production)
    return [] unless production

    ContractConnection.connected.where(linked_production_id: production.id).includes(:organization, contract: :production).order(:created_at).to_a
  end

  # The connection whose contract booked the date this one follows.
  def self.connection_for_date(show)
    return nil unless show&.follows_contract?

    connections = followed_in(show.production)
    contract_id = SpaceRental.where(id: show.linked_show&.space_rental_id).pick(:contract_id)
    connections.find { |connection| connection.contract_id == contract_id } || connections.first
  end

  # The offer, made once per contract: the contractor is notified that the
  # contract can be connected, as soon as that's a fact (they run an
  # organization of their own, the contract is live with dates ahead, and
  # nothing connects it yet). Called when a contract goes live, and when
  # someone comes to run an organization (offer_all_for). Never guessed
  # from names, and never repeated: after this it's a row on My Contracts.
  def self.offer!(contract)
    user = contractor_user(contract)
    return false unless user && contract.connect_offered_at.nil? && contract.connections.none?
    return false unless can_request?(user, contract) && dates_ahead?(contract)

    contract.update_columns(connect_offered_at: Time.current)
    ContractConnectionNotices.offer(contract, user, organizations_for(user, contract).to_a)
    true
  end

  # Someone has just come to run an organization: every live contract of
  # theirs that could now be connected is offered. One that lands by itself
  # lands, and nobody is notified about it (ContractLanding.arrive!): an
  # organization made for a contractor with several contracts made them
  # its manager, which offered the others a moment before they were
  # connected (Dan Feltey got three such notices, 2026-12-06).
  def self.offer_all_for(user)
    return unless user

    Contract.where(status: "active", connect_offered_at: nil)
            .joins(:contractor).where(contractors: { person_id: user.people.select(:id) })
            .find_each { |contract| ContractLanding.arrive!(contract) || offer!(contract) }
  end

  # "Not now": the offer leaves My Contracts and the organization's home,
  # and stays as a quiet link on the contract. It never comes back by itself.
  def self.not_now!(contract, user:)
    raise NotAllowed unless contractor?(user, contract)

    contract.update_columns(connect_offer_dismissed_at: Time.current) if contract.connect_offer_dismissed_at.nil?
    contract
  end

  # The contracts a user is offered to connect to this organization of
  # theirs: live, with dates ahead, nothing live on them, the offer not put
  # away. For the line on the organization's home. `put_away: true` keeps
  # the ones they said "Not now" to, for the one place that asks in passing
  # (starting a new production).
  def self.offers_for(user, organization, put_away: false)
    return [] unless user && organization && managed_organization_ids(user).include?(organization.id)

    scope = Contract.where(status: "active").where.not(organization_id: organization.id)
    scope = scope.where(connect_offer_dismissed_at: nil) unless put_away
    scope.joins(:contractor).where(contractors: { person_id: user.people.select(:id) })
            .where.not(id: ContractConnection.live.select(:contract_id))
            .includes(:organization, :production).select { |contract| dates_ahead?(contract) }
  end

  # The request. `production` is one of theirs; without one,
  # `new_production_name` is made into a production when it's accepted.
  # `date_answers` is what they said about dates already there (LinkedDates).
  def self.request!(contract:, user:, organization:, production: nil, new_production_name: nil, note: nil, date_answers: {})
    raise NotAllowed unless can_request?(user, contract)
    raise NotAllowed unless organizations_for(user, contract).exists?(id: organization.id)

    connection = contract.connections.create!(
      organization: contract.organization, linked_organization: organization, linked_production: production,
      new_production_name: (new_production_name.to_s.strip.presence unless production), requested_by: user,
      note: note.to_s.strip.presence, date_answers: date_answers || {}, **sales_defaults(organization)
    )
    # It connects now (Tim, 2026-11-30: "The linking will be automatic"):
    # the organization that wrote the contract said yes by sending it, so
    # there is no request for it to answer.
    connect!(connection)
  end

  # A place for a contract that is out for the contractor's signature: the
  # organization it will live in, before its dates go anywhere
  # (ContractLanding.place!). connect! finishes it when the contract goes
  # live.
  def self.place!(contract:, user:, organization:, new_production_name:, production: nil)
    contract.connections.create!(
      organization: contract.organization, linked_organization: organization, linked_production: production, status: "placed",
      new_production_name: (new_production_name.to_s.strip.presence unless production), requested_by: user, **sales_defaults(organization)
    )
  end

  # The connection itself: the production is made if a new one was named,
  # and the contract's dates go into it. Nobody is notified: it is where the
  # contract lives, not news (ContractLanding uses it too).
  def self.connect!(connection)
    return connection unless connection.requested? || connection.placed?

    ContractConnection.transaction do
      production = connection.linked_production || LinkedDates.create_production!(connection)
      connection.update!(status: "connected", linked_production: production, answered_at: Time.current)
      LinkedDates.connect!(connection)
    end
    # A list shared through this contract now belongs in their organization.
    SharedFollowersSyncJob.perform_later(organization_id: connection.linked_organization_id)
    # The people on the contract read it, and see its dates, there.
    ContractLanding.add_viewers!(connection.contract)
    connection
  end

  # Where the contractor could move a connected contract: another
  # organization they run. Only the contractor moves it.
  def self.move_targets(user, contract)
    current = contract && contract.connections.connected.first
    return Organization.none unless current && contractor?(user, contract) && contract.status_active?

    organizations_for(user, contract).where.not(id: current.linked_organization_id)
  end

  def self.can_move?(user, contract)
    move_targets(user, contract).exists?
  end

  # "Move this contract": it leaves the organization it is in and connects
  # to another of the contractor's, in one step, so it is never left
  # unconnected. Nothing already done is undone: the dates in the
  # production it leaves stay there as that organization's own and stop
  # following; `remove_coming` takes away the coming ones nobody is on
  # (LinkedDates.remove_released!). The organization that wrote the
  # contract isn't asked or notified, except when the move changes where
  # its payments go (into a balance, or to the contractor's bank account:
  # pay_target), which it is notified of.
  def self.move!(contract:, user:, organization:, production: nil, new_production_name: nil, date_answers: {}, remove_coming: false)
    current = contract.connections.connected.first
    raise NotAllowed unless current && move_targets(user, contract).exists?(id: organization.id)

    before = pay_target(contract)
    connection = ContractConnection.transaction do
      LinkedDates.release!(current)
      # dismissed_at: nothing is left on the contract's card saying it is
      # no longer connected, because it is, somewhere else.
      current.update!(status: "unlinked", ended_by: user, ended_at: Time.current, dismissed_at: Time.current)
      LinkedDates.remove_released!(current) if remove_coming
      moved = contract.connections.create!(
        organization: contract.organization, linked_organization: organization, linked_production: production,
        new_production_name: (new_production_name.to_s.strip.presence unless production), requested_by: user,
        date_answers: date_answers || {}, **sales_defaults(organization)
      )
      connect!(moved)
    end
    # Lists shared through the contract leave the first organization too.
    SharedFollowersSyncJob.perform_later(organization_id: current.linked_organization_id)
    ContractConnectionNotices.pay_to_changed(connection) if pay_target(contract.reload) != before
    connection
  end

  # The contractor takes an unanswered request back.
  def self.withdraw!(connection, user:)
    raise NotAllowed unless theirs?(connection, user)
    return connection unless connection.requested?

    connection.update!(status: "withdrawn", ended_by: user, ended_at: Time.current)
    ContractConnectionNotices.retract(connection)
    connection
  end

  # The organization's yes to a request made before contracts connected by
  # themselves. The production is made now if they asked for a new one, and
  # the contract's dates go into it.
  def self.accept!(connection, user:)
    return connection unless connection.requested?

    ContractConnection.transaction do
      production = connection.linked_production || LinkedDates.create_production!(connection)
      connection.update!(status: "connected", linked_production: production, answered_by: user, answered_at: Time.current)
      LinkedDates.connect!(connection)
    end
    ContractConnectionNotices.accepted(connection)
    # A list shared through this contract now belongs in their organization.
    SharedFollowersSyncJob.perform_later(organization_id: connection.linked_organization_id)
    connection
  end

  def self.decline!(connection, user:, note: nil)
    return connection unless connection.requested?

    connection.update!(status: "declined", answered_by: user, answered_at: Time.current, answer_note: note.to_s.strip.presence)
    ContractConnectionNotices.declined(connection)
    connection
  end

  # The daily pass: one reminder to the organization about a request nobody
  # has answered in three days.
  def self.sweep!(now: Time.current)
    ContractConnection.requested.where(reminded_at: nil).where("contract_connections.created_at < ?", now - ContractConnection::REMIND_AFTER)
                      .includes(:contract, :organization, :linked_organization).find_each do |connection|
      next unless connection.contract.status_active?

      connection.update!(reminded_at: now)
      ContractConnectionNotices.reminder(connection)
    rescue StandardError => e
      Rails.logger.error("[ContractConnections] connection #{connection.id}: #{e.class}: #{e.message}")
    end
  end

  # ---- Where a contract's payments go (Tim, 2026-11-17; a rule since 2026-12-08) ----

  # A balance comes with Pro: only an organization on Pro can be paid into.
  def self.balance_available?(organization)
    organization.present? && organization.feature_available?(:money) && CocoScoutBalance.pooled?(organization)
  end

  # The contractor's own organization this contract lives in: the one it is
  # connected to.
  def self.home_organization(contract)
    contract && contract.connections.connected.includes(:linked_organization).first&.linked_organization
  end

  # The organization whose CocoScout balance this contract's payments go
  # into right now, or nil for the contractor's bank account. Nobody
  # chooses (Tim, 2026-12-08: "the Coco Scout balance should be for the pro
  # tier ones"; before, the contractor chose): a contract connected to an
  # organization with a balance pays into it, and it stays there until the
  # organization pays people from it or withdraws it. Without a balance
  # (the Producer plan, or no organization yet) the payment is deposited in
  # the bank account the contractor already has for their own pay. Decided
  # when each payment joins a payout run, so an organization that gains or
  # loses Pro changes where the next one goes; anything already on a run
  # goes where it was going.
  def self.pay_target(contract)
    target = home_organization(contract)
    target if target && balance_available?(target)
  end

  # The contractor's side of a connection: whoever requested it, the
  # contractor themself, or anyone who runs the linked organization.
  def self.theirs?(connection, user)
    return false unless user

    connection.requested_by_id == user.id || contractor?(user, connection.contract) ||
      managed_organization_ids(user).include?(connection.linked_organization_id)
  end

  # Who in their organization sees the sales starts from what its own box
  # office chose, when it has one.
  def self.sales_defaults(organization)
    profile = TicketingProfile.find_by(organization_id: organization.id)
    return {} unless profile

    { team_manager_sales: profile.team_manager_sales, team_viewer_sales: profile.team_viewer_sales, cast_sales: profile.cast_sales }
      .select { |key, value| value.in?(ContractConnection.const_get(key.to_s.upcase)) }
  end
  private_class_method :sales_defaults
end
