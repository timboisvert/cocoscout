# frozen_string_literal: true

# The pass for the contracts that were live before a contract made its own
# mailing list and ticket page (Newsletters, steps 1 and 2; Tim, 2026-12-06).
# Run by Tim, dry first (newsletters:pass), then for real
# (newsletters:pass[apply]).
#
# For every live contract with a contractor and a production:
#   the list   the contractor's list at the organization that sells is kept
#              if there is one, made if there isn't, and its box is on that
#              organization's checkout while both switches are on
#              (ContractMailingLists). A contract that makes no list says why.
#   the page   the contractor's organization gets its ticket page: an
#              address made from its name (ContractTicketPage). Two
#              organizations with the same name get a number on the second.
#   followers  everyone already on a list kept for the contractor is kept
#              for the contractor's own organization too (SharedFollowers).
#              Past buyers are never added: only people who ticked a box
#              naming the contractor are on a list.
#
# One notification goes to each contractor's organization (its owners and
# managers), saying what it now has. A list that already has followers is
# marked at the milestone it stands at, so nobody is notified of a "first
# follower" who joined long ago.
class NewslettersPass
  Row = Struct.new(:contract, :seller, :contractor_name, :theirs, :list, :list_words, :box_words, :page_words, :left_alone, keyword_init: true)
  Result = Struct.new(:rows, :lists_made, :pages_made, :followers_kept, :notified, :failures, keyword_init: true)

  class << self
    def contracts
      Contract.where(status: "active").where.not(contractor_id: nil).where.not(production_id: nil)
              .includes(:organization, :production, :contractor).order(:organization_id, :id)
    end

    # What the pass would do, writing nothing.
    def plan
      taken = {}
      contracts.map { |contract| row_for(contract, taken: taken) }
    end

    def run!
      result = Result.new(rows: [], lists_made: 0, pages_made: 0, followers_kept: 0, notified: 0, failures: [])
      offered_by = Hash.new { |hash, key| hash[key] = [] } # contractor's organization id => sellers whose checkout shows its box
      signed_up_by = Hash.new { |hash, key| hash[key] = [] } # ...and those whose course sign-up page does
      paged = {}
      taken = {}

      contracts.each do |contract|
        row = row_for(contract, taken: taken)
        theirs = row.theirs
        begin
          unless row.left_alone
            had = ContractMailingLists.list_for(contract.organization, contract.contractor_id)
            # With no organization of the contractor's to notify once, the
            # contractor is notified the usual way, on My (ContractMailingLists).
            list = theirs ? quietly_ensure!(contract) : ContractMailingLists.ensure!(contract)
            mark_standing!(list) if list
            result.lists_made += 1 if list && had.nil?
            if theirs && list && box_showing?(list, contract)
              (course_only?(contract) ? signed_up_by : offered_by)[theirs.id] |= [ contract.organization.name ]
            end
            row.list = list
          end
          if theirs && ContractTicketPage.page?(theirs)
            result.pages_made += 1 unless TicketingProfile.exists?(organization_id: theirs.id)
            paged[theirs.id] ||= ContractTicketPage.profile!(Organization.find(theirs.id))
          end
        rescue StandardError => e
          result.failures << "contract #{contract.id}: #{e.class}: #{e.message}"
        end
        result.rows << row
      end

      paged.each_value do |profile|
        organization = profile.organization
        result.followers_kept += SharedFollowers.sync!(organization)
        result.notified += notify!(organization, profile, offered_by[organization.id], signed_up_by[organization.id])
      rescue StandardError => e
        result.failures << "#{organization.name}: #{e.class}: #{e.message}"
      end
      result
    end

    private

    def row_for(contract, taken:)
      seller = contract.organization
      theirs = ContractConnection.connected.where(contract_id: contract.id).includes(:linked_organization).first&.linked_organization
      list = ContractMailingLists.list_for(seller, contract.contractor_id)
      left_alone = ContractMailingLists.left_alone_because(contract)
      Row.new(contract: contract, seller: seller, contractor_name: contract.contractor&.name || contract.contractor_name, theirs: theirs, list: list,
              list_words: list_words(list, left_alone), box_words: box_words(list, contract, left_alone),
              page_words: page_words(theirs, taken), left_alone: left_alone)
    end

    def list_words(list, left_alone)
      return "Kept: \"#{list.name}\", #{SharedFollowers.count(list)} followers" if list
      return "None" if left_alone

      "Made"
    end

    def box_words(list, contract, left_alone)
      return "Not on a checkout" if left_alone
      seller = possessive(contract.organization.name)
      return "Not showing: #{seller} checkout shows no mailing list boxes" unless FollowCheckout.shown?(contract.organization)
      return "Not showing: the contractor switched it off" if list && !list.contractor_offers

      # A course under contract has a sign-up page, not a checkout.
      place = course_only?(contract) ? "sign-up page" : "checkout"
      "On #{seller} #{place} for #{contract.production.name}, saying \"#{ContractMailingLists.box_words_for(contract)}\""
    end

    def page_words(theirs, taken)
      return "None: the contract isn't connected to an organization of the contractor's" unless theirs
      return "None: no contract is connected to it" unless ContractTicketPage.page?(theirs)

      profile = TicketingProfile.find_by(organization_id: theirs.id)
      return "Kept: cocoscout.com/tickets/#{profile.slug}#{' (its box office)' if profile.enabled?}" if profile

      # taken: address => the organization that takes it first in this pass.
      # Built by id, so the unsaved profile never sits on the organization.
      slug = TicketingProfile.new(organization_id: theirs.id).tap(&:valid?).slug
      taken[slug] ||= theirs.id
      numbered = taken[slug] == theirs.id ? "" : " (another organization in this pass takes that address first, so this one gets a number)"
      "Made: cocoscout.com/tickets/#{slug}#{numbered}"
    end

    # The list, with no notice of its own: the pass sends one for everything.
    def quietly_ensure!(contract)
      organization = contract.organization
      list = ContractMailingLists.list_for(organization, contract.contractor_id) ||
             organization.mailing_lists.create!(kind: "group", contractor: contract.contractor, name: contract.contractor.name,
                                                shared_with_contractor: true)
      list.update_columns(shared_with_contractor: true) unless list.shared_with_contractor
      list.update_columns(box_notified_at: Time.current) if list.box_notified_at.nil? && box_showing?(list, contract)
      list
    end

    # A list that already has followers stands at the milestone it has
    # reached, so nobody is notified of a "first follower" from long ago.
    def mark_standing!(list)
      standing = ContractMailingLists.milestone_reached(SharedFollowers.count(list)).to_i
      list.update_columns(milestone_notified: standing) if standing > list.milestone_notified
    end

    def box_showing?(list, contract)
      list.contractor_offers && FollowCheckout.shown?(contract.organization) && ContractMailingLists.offering?(contract)
    end

    # A contract whose box is on a course's sign-up page and on no checkout.
    def course_only?(contract)
      !contract.tickets_answer.cocoscout? && ContractMailingLists.course_sign_up?(contract)
    end

    def possessive(name) = name.to_s.end_with?("s") ? "#{name}'" : "#{name}'s"

    # One notification to the owners and managers of a contractor's
    # organization. Returns how many people were notified.
    # sellers: whose checkout shows its box. runners: whose course sign-up
    # page does.
    def notify!(organization, profile, sellers, runners = [])
      also = +""
      if sellers.any?
        also << " #{sellers.to_sentence} #{sellers.one? ? 'offers' : 'offer'} your mailing list at checkout when #{sellers.one? ? 'it sells' : 'they sell'} your tickets."
      end
      if runners.any?
        also << " #{runners.to_sentence} #{runners.one? ? 'offers' : 'offer'} your mailing list when people register for your courses."
      end
      shows = ContractTicketPage.tickets?(organization)
      courses = ContractTicketPage.courses?(organization)
      what = if courses && shows then "every date and course"
      elsif courses then "every course"
      else "every date"
      end
      routes = Rails.application.routes.url_helpers
      people = ([ organization.owner ] + User.where(id: organization.organization_roles.where(company_role: "manager").select(:user_id)).to_a).compact.uniq
      people.count do |user|
        Notifier.deliver(user: user, category: ContractMailingLists::CATEGORY, kind: "ticket_page_ready", template_key: "ticket_page_ready",
                         variables: { organization_name: organization.name, page_address: "cocoscout.com/tickets/#{profile.slug}", what: what, also: also },
                         path: (courses && !shows ? routes.manage_courses_with_you_path : routes.manage_ticketing_path), organization: organization, subject: profile)
        true
      rescue StandardError => e
        Rails.logger.error("[NewslettersPass] notify #{user.id}: #{e.class}: #{e.message}")
        false
      end
    end
  end
end
