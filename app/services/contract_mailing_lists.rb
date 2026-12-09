# frozen_string_literal: true

# The mailing list a contract makes (Newsletters, step 1; Tim, 2026-12-06:
# "automatically have a mailing list", "part of the contract", "by default
# it's on").
#
# An organization that sells a contractor's tickets on CocoScout keeps one
# list for that contractor (MailingList#contractor). A live contract with
# the switch on (contracts.offers_mailing_list) makes that list if there
# isn't one, and its box joins the checkout of the contract's production
# (MailingList.for_checkout). Two switches decide whether the box shows,
# and both must be on:
#
#   the seller's      per contract, on the Tickets step and afterwards with
#                     no amendment (the production's Checkout boxes)
#   the contractor's  on the list itself (mailing_lists.contractor_offers),
#                     for everything that organization sells for them
#
# Either side can change the box's words; the other is notified, and both
# pages say who changed them and when. Switching anything off removes
# nobody from a list.
#
# Notices are notifications, never emails (Tim: fewer emails, more
# notifications), written in FollowerTemplates.
class ContractMailingLists
  # Followers on the list at which the contractor's side is notified, once each.
  MILESTONES = [ 1, 25, 100, 250, 500, 1000 ].freeze
  WORDS_LIMIT = 80
  CATEGORY = "followers"

  class << self
    # Whether a contract puts its contractor's box on checkout: live, sold
    # on CocoScout, and its own switch on.
    def offering?(contract)
      contract.status_active? && contract.offers_mailing_list && contract.contractor_id.present? &&
        contract.production_id.present? && sold_here?(contract)
    end

    # A contract has a page of the seller's for the box to be on: its
    # tickets are sold on CocoScout, or a run of a course under it takes
    # registrations (Newsletters, step 1, item 7). The contractor is the
    # course's producer, whoever teaches it (Tim, 2026-12-06).
    def sold_here?(contract)
      contract.tickets_answer.cocoscout? || course_sign_up?(contract)
    end

    # The runs of a course under a contract that have a sign-up page: open
    # ones, whether registration has opened yet or not.
    def course_runs(contract)
      CourseOffering.where(contract_id: contract.id, status: "open")
    end

    def course_sign_up?(contract) = course_runs(contract).exists?

    # The organization's list for a contractor: the oldest one still in use.
    def list_for(organization, contractor_id)
      return nil if organization.nil? || contractor_id.nil?

      organization.contractor_boxes.active.where(kind: "group", source_list_id: nil, contractor_id: contractor_id).order(:id).first
    end

    # Why a contract makes no list, or nil when it does (the pass's dry run
    # reads this too).
    def left_alone_because(contract)
      return "The contract isn't live." unless contract.status_active?
      return "The contract has no contractor or no production." if contract.contractor_id.nil? || contract.production_id.nil?
      unless sold_here?(contract)
        return "No run of the course is open for registration, so there is no sign-up page." if CourseOffering.where(contract_id: contract.id).exists?

        return "Tickets aren't sold on CocoScout under this contract, so there is no CocoScout checkout."
      end
      return "The switch is off on the contract." unless contract.offers_mailing_list
      return "#{contract.organization.name} archived its list for #{contract.contractor.name}." if archived_only?(contract)

      nil
    end

    # A contract took effect, or its switch or its tickets changed: its
    # contractor's list exists from here on, and the contractor's side is
    # notified the first time the box is on a checkout. Safe to call again.
    def ensure!(contract)
      return nil if left_alone_because(contract)

      organization = contract.organization
      list = list_for(organization, contract.contractor_id) ||
             MailingList.create!(organization: organization, kind: "group", contractor: contract.contractor, name: contract.contractor.name,
                                 shared_with_contractor: true)
      announce!(list)
      list
    end

    # The first time the box is really on a checkout, the contractor's side
    # is notified, once. Nothing is said while the seller's checkout shows no
    # boxes at all, or while either switch is off.
    def announce!(list)
      return unless list&.for_contractor? && list.box_notified_at.nil? && list.contractor_offers
      return unless FollowCheckout.shown?(list.organization) && on_a_checkout?(list)

      list.update_columns(box_notified_at: Time.current)
      # A box whose only place is a course's sign-up page is announced in a
      # course's words.
      course = first_course(list) unless offering_contracts(list).any? { |contract| contract.tickets_answer.cocoscout? }
      if course
        notify_contractor_side(list, "mailing_list_offered_course", production_name: course.production.name)
      else
        notify_contractor_side(list, "mailing_list_offered")
      end
    end

    # The seller switched its checkout's boxes on (Mailing list settings):
    # every contractor's box that was waiting is announced.
    def announce_waiting!(organization)
      organization.contractor_boxes.active.where(kind: "group", source_list_id: nil, box_notified_at: nil)
                  .find_each { |list| announce!(list) }
    end

    # Whether the seller's switch is on for any live contract: the same
    # rule MailingList.for_checkout reads, production by production.
    def offered_anywhere?(list)
      offering_contracts(list).exists?
    end

    # ...and one of those contracts sells its tickets on CocoScout, so there
    # is a checkout for the box to be on.
    def on_a_checkout?(list)
      offering_contracts(list).any? { |contract| sold_here?(contract) }
    end

    # The productions whose checkout the box can be on: the seller's switch
    # on for the contract, and tickets for the production sold on CocoScout
    # (the contract says so, or the seller has dates of it listed). A
    # course, or a show sold somewhere else, has no checkout to name.
    def checkout_productions(list)
      contracts = offering_contracts(list).includes(:production).to_a
      listed = TicketListing.where(organization_id: list.organization_id, production_id: contracts.map(&:production_id)).distinct.pluck(:production_id)
      shows = contracts.select { |contract| contract.tickets_answer.cocoscout? || listed.include?(contract.production_id) }.map(&:production)
      (shows + course_productions(list)).uniq.sort_by { |production| production.name.to_s.downcase }
    end

    # The courses among them: a run under one of those contracts is open,
    # so the box is on its sign-up page.
    def course_productions(list)
      CourseOffering.where(contract_id: offering_contracts(list).select(:id), status: "open").includes(:production).map(&:production)
                    .uniq.sort_by { |production| production.name.to_s.downcase }
    end

    def offering_contracts(list)
      Contract.where(organization_id: list.organization_id, contractor_id: list.contractor_id, status: "active", offers_mailing_list: true)
              .where.not(production_id: nil)
    end

    # What the box says for a contract, before or after its list exists
    # (the Tickets step shows it on a draft).
    def box_words_for(contract)
      list_for(contract.organization, contract.contractor_id)&.box_words ||
        MailingList.contractor_words(contract.contractor&.name.presence || contract.contractor_name.presence || "the contractor")
    end

    # ---- Who is on the other side ---------------------------------------

    # The contractor's own organizations: the ones a contract with this
    # contractor is connected to.
    def contractor_organizations(list)
      return [] unless list&.for_contractor?

      ContractConnection.connected.where(organization_id: list.organization_id)
                        .where(contract_id: Contract.where(contractor_id: list.contractor_id).select(:id))
                        .includes(:linked_organization).order(:answered_at).map(&:linked_organization).compact.uniq
    end

    # The one the box names: the most recently connected.
    def contractor_organization(list)
      contractor_organizations(list).last
    end

    # ---- The words --------------------------------------------------------

    # What a box may say: one line of plain words, with no link in it.
    def words_problem(words)
      words = words.to_s.squish
      return "Keep the text to #{WORDS_LIMIT} characters or fewer." if words.length > WORDS_LIMIT
      return "The text can't hold a link." if words.match?(%r{https?:|www\.|\S\.(com|org|net|co|io)\b}i)

      nil
    end

    # Either side changes the words on a contractor's box. Blank goes back
    # to the usual words. The other side is notified. organization: the one
    # the person changing them is acting for.
    def change_words!(list, words, by:, organization:)
      words = words.to_s.squish
      words = "" if words == list.usual_words
      return list if words == list.checkout_words.to_s

      list.update!(checkout_words: words.presence, words_changed_at: Time.current, words_changed_by: by,
                   words_changed_by_organization: organization)
      extra = { changer_name: organization&.name.to_s }
      if organization && organization.id == list.organization_id
        notify_contractor_side(list, "mailing_list_words_changed", extra)
      else
        notify_seller(list, "mailing_list_words_changed", extra)
      end
      list
    end

    # ---- The switches -----------------------------------------------------

    # The contractor's own switch, for everything this organization sells
    # for them. The seller is notified.
    def set_contractor_offers!(list, on)
      on = on ? true : false
      return list if list.contractor_offers == on

      list.update!(contractor_offers: on)
      notify_seller(list, on ? "mailing_list_contractor_on" : "mailing_list_contractor_off")
      announce!(list) if on
      list
    end

    # The seller's switch for one production: every live contract it has
    # with that contractor for it. The contractor's side is notified.
    def set_offered!(list, production, on)
      on = on ? true : false
      contracts = Contract.where(organization_id: list.organization_id, production_id: production.id,
                                 contractor_id: list.contractor_id, status: "active").where.not(offers_mailing_list: on).to_a
      return list if contracts.empty?

      announced = list.box_notified_at.present?
      contracts.each { |contract| contract.update!(offers_mailing_list: on) }
      # A box that has never been announced is announced by the contract's
      # own hook; one notice, not two.
      notify_contractor_side(list, on ? "mailing_list_seller_on" : "mailing_list_seller_off", production_name: production.name) if announced
      list
    end

    # The seller's switch for a contractor, everywhere at once (the page of
    # boxes in Newsletters settings): every live contract it has with that
    # contractor. The contractor's side is notified once, naming the
    # productions it changed.
    def set_offered_everywhere!(list, on)
      on = on ? true : false
      contracts = ContractorBoxes.live_contracts(list).where.not(offers_mailing_list: on).includes(:production).to_a
      return list if contracts.empty?

      announced = list.box_notified_at.present?
      contracts.each { |contract| contract.update!(offers_mailing_list: on) }
      names = contracts.filter_map { |contract| contract.production&.name }.uniq.sort.to_sentence
      notify_contractor_side(list, on ? "mailing_list_seller_on" : "mailing_list_seller_off", production_name: names) if announced
      list
    end

    # ---- Followers reached -------------------------------------------------

    # The seller's switch for one course run: its own contract's. The
    # contractor's side is notified.
    def set_offered_for_course!(list, offering, on)
      on = on ? true : false
      contract = offering.contract
      return list unless list && contract&.status_active? && contract.contractor_id == list.contractor_id && contract.offers_mailing_list != on

      # A box that has never been announced is announced by the contract's
      # own hook; one notice, not two.
      announced = list.box_notified_at.present?
      contract.update!(offers_mailing_list: on)
      notify_contractor_side(list, on ? "mailing_list_seller_on" : "mailing_list_seller_off", production_name: offering.production.name) if announced
      list
    end

    # Someone joined a contractor's list: the contractor's side is notified
    # at the first follower and at each milestone, once each.
    def after_join(list)
      return unless list&.for_contractor? && list.source_list_id.nil? && !list.archived?

      count = list.followers.emailable.count
      reached = MILESTONES.select { |milestone| milestone <= count }.max
      return if reached.nil? || reached <= list.milestone_notified

      list.update_columns(milestone_notified: reached)
      if reached == 1
        notify_contractor_side(list, "mailing_list_first_follower")
      else
        notify_contractor_side(list, "mailing_list_milestone", follower_count: ActiveSupport::NumberHelper.number_to_delimited(reached), milestone: reached)
      end
    rescue StandardError => e
      # A notice that can't be sent never fails someone joining a list.
      Rails.logger.error("[ContractMailingLists] after_join #{list&.id}: #{e.class}: #{e.message}")
      nil
    end

    # ---- What the box brought, on the contractor's Ticket sales -----------

    # "38 of the 96 people who bought online chose to follow The Holly
    # Problem." For the contracts behind one of the contractor's productions:
    # the people who bought online from the seller since the contractor's box
    # was first on its checkout, and how many of them ticked it. People are
    # counted by email address. nil until somebody has ticked the box, so
    # the line is never a nought.
    def follow_words(contracts)
      followed = bought = 0
      name = nil
      Array(contracts).each do |contract|
        list = list_for(contract.organization, contract.contractor_id)
        counts = list && checkout_follows(list, contract.production_id)
        next unless counts

        followed += counts[:followed]
        bought += counts[:bought]
        name ||= list.contractor_display_name
      end
      return nil if followed.zero?
      return "The one person who bought online chose to follow #{name}." if bought == 1
      return "All #{delimited(bought)} people who bought online chose to follow #{name}." if followed == bought

      "#{delimited(followed)} of the #{delimited(bought)} people who bought online chose to follow #{name}."
    end

    # { followed:, bought: } for one production the seller sells, or nil.
    # "Since the box was first on its checkout": when the contractor's side
    # was notified of it, or the first order that ticked it if that came
    # earlier (a list kept before contracts made them).
    def checkout_follows(list, production_id)
      return nil unless list&.for_contractor? && production_id

      orders = TicketOrder.was_paid.where(organization_id: list.organization_id, channel: %w[online embed api])
                          .where(ticket_listing_id: TicketListing.where(production_id: production_id).select(:id))
                          .where.not(buyer_email: nil).where.not(paid_at: nil)
      ticked = orders.where("follow_list_ids @> ?", [ list.id ].to_json)
      since = [ list.box_notified_at, ticked.minimum(:paid_at) ].compact.min
      return nil unless since

      bought = orders.where(paid_at: since..).distinct.count(:buyer_email)
      return nil if bought.zero?

      { followed: ticked.where(paid_at: since..).distinct.count(:buyer_email), bought: bought }
    end

    # "3 of the 8 people who registered online chose to follow Dan Feltey.",
    # for one run of a course under a contract: the people registered on
    # its sign-up page since the contractor's box was first there, and how
    # many of them ticked it. nil until somebody has, so never a nought.
    def course_follow_words(offering)
      contract = offering.contract
      list = contract && list_for(contract.organization, contract.contractor_id)
      return nil unless list

      registered = offering.course_registrations.where(status: "confirmed", channel: "online").where.not(paid_at: nil)
      ticked = registered.where("follow_list_ids @> ?", [ list.id ].to_json)
      since = [ list.box_notified_at, ticked.minimum(:paid_at) ].compact.min
      return nil unless since

      all = registered.where(paid_at: since..).count
      followed = ticked.where(paid_at: since..).count
      return nil if followed.zero?

      name = list.contractor_display_name
      return "The one person who registered online chose to follow #{name}." if all == 1
      return "All #{delimited(all)} people who registered online chose to follow #{name}." if followed == all

      "#{delimited(followed)} of the #{delimited(all)} people who registered online chose to follow #{name}."
    end

    # The milestone a list already stands at, for lists that had followers
    # before milestones were counted (the pass).
    def milestone_reached(count)
      MILESTONES.select { |milestone| milestone <= count }.max || 0
    end

    private

    # The first open course run among a list's offering contracts.
    def first_course(list)
      CourseOffering.where(contract_id: offering_contracts(list).select(:id), status: "open").includes(:production).order(:id).first
    end

    def archived_only?(contract)
      scope = contract.organization.contractor_boxes.where(kind: "group", source_list_id: nil, contractor_id: contract.contractor_id)
      scope.where.not(archived_at: nil).exists? && !scope.active.exists?
    end

    # Owners and managers of each organization the contractor runs; with no
    # organization connected, the contractor.
    def notify_contractor_side(list, key, extra = {})
      routes = Rails.application.routes.url_helpers
      theirs = contractor_organizations(list)
      if theirs.any?
        theirs.each do |organization|
          words = extra.except(:milestone).merge(cost_line: cost_line(organization, extra[:milestone]))
          runs(organization).each { |user| deliver(user, key, list, words, path: routes.manage_newsletter_followers_path, organization: organization) }
        end
      elsif (user = list.contractor.person&.user)
        deliver(user, key, list, extra.except(:milestone), path: routes.my_followers_path, organization: nil)
      end
    end

    # What an email to that many followers costs the contractor's own
    # organization today: a small line on the milestone (Tim, 2026-12-06, so
    # producers "understand in that moment in small ways why it's a good
    # value"). Empty for any other notice.
    def cost_line(organization, count)
      return "" unless count.to_i.positive?

      allowance = FollowerEmailAllowance.new(organization)
      cents = allowance.cost_cents(count)
      if cents.positive?
        " An email to them about your next date costs #{ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)}."
      else
        " An email to them about your next date uses #{delimited(count)} of your email credits."
      end
    end

    def notify_seller(list, key, extra = {})
      path = Rails.application.routes.url_helpers.manage_mailing_list_settings_path(section: "contractors")
      runs(list.organization).each { |user| deliver(user, key, list, extra, path: path, organization: list.organization) }
    end

    def runs(organization)
      ([ organization.owner ] + User.where(id: organization.organization_roles.where(company_role: "manager").select(:user_id)).to_a).compact.uniq
    end

    def deliver(user, key, list, extra, path:, organization:)
      Notifier.deliver(user: user, category: CATEGORY, kind: key, template_key: key, variables: variables(list).merge(extra),
                       path: path, organization: organization, subject: list)
    rescue StandardError => e
      Rails.logger.error("[ContractMailingLists] #{key} to user #{user&.id}: #{e.class}: #{e.message}")
      nil
    end

    def variables(list)
      contractor = list.contractor_display_name.to_s
      seller = list.organization.name
      { organization_name: seller, organization_possessive: possessive(seller), contractor_name: contractor,
        contractor_possessive: possessive(contractor), box_words: list.box_words, production_name: "", follower_count: "", changer_name: "", cost_line: "" }
    end

    def possessive(name) = name.to_s.end_with?("s") ? "#{name}'" : "#{name}'s"

    def delimited(number) = ActiveSupport::NumberHelper.number_to_delimited(number)
  end
end
