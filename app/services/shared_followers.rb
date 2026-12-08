# frozen_string_literal: true

# Followers through the contract (Tim, 2026-11-17; turned around 2026-12-07:
# "It's not really our list, it's their list"). An organization that sells a
# contractor's tickets offers the contractor's mailing list at its checkout
# (a box, MailingList#contractor). The people who tick it follow the
# contractor, not the seller: the seller's side keeps only the box (its
# words, both switches, and a count), never a list of people.
#
# Where the contractor's side has them follows one rule:
#   - a contract connected to an organization they run: they are that
#     organization's own followers, on its main list (sync!), with where
#     they joined recorded. It emails them from its own email credits.
#   - a contract that isn't connected to an organization of their own, or
#     is connected to one they don't run: on My, in My Followers. They look
#     and search. Nothing is sent from there. The box keeps them until an
#     organization is connected, and the first sync brings them all.
#
# These followers are for use on CocoScout (Tim, 2026-12-06: "No more
# downloading the mailing list for contractors. It's only for use on
# CocoScout"). Nothing here downloads or copies them: a row carries the
# name, what was bought and when, and the address with all but its first
# letter hidden, and the search goes by name only (a search by address
# would give the hidden letters away one at a time).
#
# A window (My, an organization's Newsletters page) shows only people still
# following the sharing organization's list and never bounced or complained
# anywhere.
class SharedFollowers
  # email: as shown (partly hidden for a seller's follower, see hide).
  # key: the address itself, to keep one row per person; never shown.
  Row = Struct.new(:name, :email, :joined_at, :from, :key, keyword_init: true)
  NO_DOWNLOAD = "These followers are for use on CocoScout, so the list can't be downloaded or copied."

  # An address as a contractor sees it: "j••••@example.com". Always four
  # dots, so it doesn't say how long the name is.
  def self.hide(email)
    local, domain = email.to_s.split("@", 2)
    return "" if local.blank? || domain.blank?

    "#{local[0]}••••@#{domain}"
  end

  # The contracts through which a user is shared anything: the ones they're
  # on, live or finished. A finished contract keeps its followers (they
  # asked to hear about the contractor's shows); a draft or a canceled one
  # shares nothing.
  def self.contracts_for(user)
    return Contract.none unless user

    Contract.visible_to(user).where(status: %w[active completed])
  end

  # Every list shared with a user through a contract they're on.
  def self.lists_for(user)
    contracts = contracts_for(user)
    return MailingList.none unless contracts.exists?

    MailingList.active.where(shared_with_contractor: true, source_list_id: nil)
               .where(contractor_id: contracts.select(:contractor_id))
               .includes(:organization, :contractor).order(:name)
  end

  # The organization of the user's own that a list has moved into, if any:
  # one they run, connected to a contract with the list's contractor.
  def self.home_organization(user, list)
    managed = ContractConnections.managed_organization_ids(user)
    return nil if managed.empty?

    ContractConnection.connected.where(organization_id: list.organization_id, linked_organization_id: managed)
                      .where(contract_id: contracts_for(user).where(contractor_id: list.contractor_id).select(:id))
                      .includes(:linked_organization).order(:answered_at).first&.linked_organization
  end

  # The lists a user sees on My: the ones that haven't moved into an
  # organization they run.
  def self.my_lists(user)
    lists_for(user).reject { |list| home_organization(user, list) }
  end

  # ...and the ones that have, with where: [[list, organization], ...].
  def self.moved_lists(user)
    lists_for(user).filter_map { |list| (home = home_organization(user, list)) && [ list, home ] }
  end

  # The lists shared with an organization: a contract with the list's
  # contractor is connected to it.
  def self.lists_for_organization(organization)
    return MailingList.none unless organization

    contractors = Contract.where(id: ContractConnection.connected.where(linked_organization_id: organization.id).select(:contract_id))
                          .select(:contractor_id)
    MailingList.active.where(shared_with_contractor: true, source_list_id: nil, contractor_id: contractors)
               .where.not(organization_id: organization.id).includes(:organization, :contractor).order(:name)
  end

  # Whether a user is shared a list at all (the door to every window).
  def self.shared_with?(user, list)
    list&.shared? && lists_for(user).exists?(id: list.id)
  end

  def self.count(list)
    box_memberships(list).count
  end

  # How many joined a list in the last 30 days and are still following.
  def self.joined_lately(list)
    box_memberships(list).where(mailing_list_memberships: { created_at: 30.days.ago.. }).count
  end

  # Everyone on a list who is still following, newest first, with when they
  # joined and what they bought. `q` narrows by name only.
  def self.rows(list, q: nil, limit: nil)
    memberships(list, q: q, limit: limit).map { |membership| row(membership, list, production_ids(list)) }
  end

  # The same, across every list shared with one organization: one row per
  # person (the newest), newest first.
  def self.rows_for(lists, q: nil)
    seen = Set.new
    lists.flat_map { |list| memberships(list, q: q).map { |membership| [ membership, list ] } }
         .sort_by { |membership, _| membership.created_at }.reverse
         .filter_map { |membership, list| row(membership, list, production_ids(list)) if seen.add?(membership.follower.email) }
  end

  def self.memberships(list, q: nil, limit: nil)
    scope = box_memberships(list).includes(follower: { follower_sources: %i[production show] }).order(created_at: :desc)
    if q.present?
      needle = "%#{Follower.sanitize_sql_like(q.to_s.strip)}%"
      scope = scope.where("followers.name ILIKE :q", q: needle)
    end
    limit ? scope.limit(limit) : scope
  end

  def self.production_ids(list)
    # A course run tied to one of the contractor's contracts may sit in a
    # production of its own.
    courses = CourseOffering.where(contract_id: Contract.where(organization_id: list.organization_id, contractor_id: list.contractor_id).select(:id))
                            .distinct.pluck(:production_id)
    list.contract_productions.pluck(:id) | list.mailing_list_productions.pluck(:production_id) | courses
  end

  def self.row(membership, list, production_ids)
    follower = membership.follower
    Row.new(name: follower.name, email: hide(follower.email), joined_at: membership.created_at,
            from: from_words(follower, list, production_ids), key: follower.email)
  end

  # ---- People who followed from the organization's own ticket page ------
  # (TicketPageFollow; Newsletters, step 2). They are the organization's own
  # followers, so their address shows in full, and the search reads it too.

  def self.page_followers?(organization)
    organization.present? && page_followers(organization).exists?
  end

  def self.page_followers(organization)
    organization.followers.emailable.where(id: FollowerSource.where(kind: "page").select(:follower_id))
  end

  def self.page_rows(organization, q: nil)
    scope = page_followers(organization).includes(:follower_sources)
    if q.present?
      needle = "%#{Follower.sanitize_sql_like(q.to_s.strip)}%"
      scope = scope.where("followers.name ILIKE :q OR followers.email ILIKE :q", q: needle)
    end
    scope.map do |follower|
      joined = follower.follower_sources.select { |source| source.kind == "page" }.map(&:occurred_at).min
      Row.new(name: follower.name, email: follower.email, joined_at: joined, from: "Followed from your ticket page", key: follower.email)
    end
  end

  # Everyone an organization's Newsletters page lists: the followers of the
  # lists other organizations keep for it, and the people who followed from
  # its ticket page. One row per person (the newest), newest first.
  def self.all_rows(organization, lists, q: nil)
    seen = Set.new
    (rows_for(lists, q: q) + page_rows(organization, q: q)).sort_by(&:joined_at).reverse.select { |row| seen.add?(row.key) }
  end

  # "Bought tickets to The Holly Problem, Friday, December 18", or "Added
  # by Stars & Garters". The date is the show's, in the seller's time zone.
  def self.from_words(follower, list, production_ids)
    ticket = ticket_source(follower, production_ids)
    return "Added by #{list.organization.name}" unless ticket

    zone = Time.find_zone(list.organization.time_zone.presence) || Time.zone
    day = ticket.show&.date_and_time&.in_time_zone(zone)&.strftime("%A, %B %-d")
    # A course: the day is its first session's.
    return [ "Registered for #{ticket.production&.name || 'a course'}", day ].compact.join(", ") if ticket.kind == "course"

    [ "Bought tickets to #{ticket.production&.name || 'a show'}", day ].compact.join(", ")
  end

  # The newest ticket sale, or course registration, that put a follower on
  # a list.
  def self.ticket_source(follower, production_ids)
    follower.follower_sources.select { |source| %w[checkout course].include?(source.kind) && production_ids.include?(source.production_id) }
            .max_by(&:occurred_at)
  end

  # ---- The contractor's own list ----------------------------------------

  # Who a box has brought: everyone who ticked it and is still following,
  # and never bounced or complained anywhere.
  def self.box_memberships(list)
    list.mailing_list_memberships.joins(:follower).merge(Follower.emailable)
  end

  # The list a shared one used to be copied onto, before the contractor's
  # followers went straight onto its main list (NewslettersListsMove folds
  # these in). Kept so an email already sent to one keeps its report.
  def self.received_list(organization, list)
    MailingList.where(organization_id: organization.id, source_list_id: list.id).first
  end

  # Feeds an organization its own followers, on every plan (Tim,
  # 2026-12-07: "it's their list, it should be their list on their
  # account... we should be feeding it"): everyone who ticked its box at a
  # seller's checkout becomes its own follower, on its main list, with
  # where they joined recorded (a "shared" source that names the seller's
  # box). Someone who unsubscribed from this organization, or bounced, is
  # never re-added; someone it already had is only put on the list. A box
  # brings each person once: someone the organization later takes off its
  # list is not put back. Safe to run again. Returns how many it added.
  def self.sync!(organization)
    return 0 unless organization

    added = 0
    main = nil
    lists_for_organization(organization).each do |box|
      main ||= MailingList.main_for!(organization)
      from = [ box.id, received_list(organization, box)&.id ].compact
      had = organization.followers.where(id: FollowerSource.where(kind: "shared", mailing_list_id: from).select(:follower_id)).pluck(:email).to_set
      productions = production_ids(box)
      box_memberships(box).includes(follower: :follower_sources).find_each do |membership|
        source = membership.follower
        next if had.include?(source.email)

        Follower.transaction do
          mine = Follower.for!(organization, source.email, name: source.name)
          next unless mine.subscribed?

          # The source first: it is what keeps this follower's address hidden
          # and off the organization's own servers (Follower#through_others_only?).
          mine.follower_sources.create!(kind: "shared", mailing_list: box, occurred_at: membership.created_at,
                                        production_id: own_production_id(organization, box, ticket_source(source, productions)))
          main.mailing_list_memberships.find_or_create_by!(follower: mine)
          added += 1
        end
      end
    end
    added
  end

  # An organization's followers who joined at one seller's box, and can be
  # written to. `since` keeps the ones who ticked the box from then on.
  def self.joined_through(organization, box, since: nil)
    from = [ box.id, received_list(organization, box)&.id ].compact
    sources = FollowerSource.where(kind: "shared", mailing_list_id: from)
    sources = sources.where(occurred_at: since..) if since
    organization.followers.emailable.where(id: sources.select(:follower_id))
  end

  # The organization's own production for a ticket sale at the seller's:
  # the one the contract for that show is connected to, when there is one.
  def self.own_production_id(organization, list, ticket)
    return nil unless ticket&.production_id

    ContractConnection.connected.where(organization_id: list.organization_id, linked_organization_id: organization.id)
                      .where(contract_id: Contract.where(contractor_id: list.contractor_id, production_id: ticket.production_id).select(:id))
                      .where.not(linked_production_id: nil).pick(:linked_production_id)
  end

  # A list changed (someone joined it): bring every organization it's
  # shared with up to date.
  def self.sync_list!(list)
    return unless list&.shared?

    Organization.where(id: ContractConnection.connected
                                             .where(contract_id: Contract.where(contractor_id: list.contractor_id).select(:id))
                                             .select(:linked_organization_id))
                .find_each { |organization| sync!(organization) }
  end
end
