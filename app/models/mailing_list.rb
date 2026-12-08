# frozen_string_literal: true

# An organization's list of followers (Mailing lists, V1.1). Each
# organization has one main list, named after it; groups are its other
# lists, which can collect from productions at checkout.
#
# A row with a contractor is not a list of the organization's at all: it is
# the box its checkout offers for a contractor whose tickets it sells
# (ContractMailingLists). The people who tick it follow the contractor, in
# the contractor's own organization (SharedFollowers.sync!); the row keeps
# the box's words, both switches, and who ticked it. It is reached through
# Organization#contractor_boxes, never #mailing_lists (Tim, 2026-12-07:
# "It's not really our list, it's their list").
class MailingList < ApplicationRecord
  KINDS = %w[main group].freeze

  belongs_to :organization
  # A list for a contractor (Tim, 2026-11-17): it collects from every
  # production that contractor has under a live contract, and is shared
  # with everyone on those contracts (SharedFollowers).
  belongs_to :contractor, optional: true
  # In the organization a list was shared with, on Pro: the list it came
  # from. Its followers are that organization's own (SharedFollowers.sync!).
  belongs_to :source_list, class_name: "MailingList", optional: true
  has_many :mailing_list_memberships, dependent: :destroy
  has_many :followers, through: :mailing_list_memberships
  has_many :mailing_list_productions, dependent: :destroy
  has_many :productions, through: :mailing_list_productions
  has_many :follower_sources, dependent: :nullify
  # Who last changed a contractor's box's words (either side can), and for
  # which organization (ContractMailingLists.change_words!).
  belongs_to :words_changed_by, class_name: "User", optional: true
  belongs_to :words_changed_by_organization, class_name: "Organization", optional: true

  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, presence: true
  validates :kind, inclusion: { in: KINDS }
  validate :contractor_is_this_organizations
  validate :contractors_words_fit

  scope :active, -> { where(archived_at: nil) }
  # An organization's own lists, and the boxes it offers for contractors.
  scope :own, -> { where(contractor_id: nil) }
  scope :boxes, -> { where.not(contractor_id: nil) }
  scope :main_first, -> { order(Arel.sql("CASE WHEN mailing_lists.kind = 'main' THEN 0 ELSE 1 END"), :name) }

  def main? = kind == "main"
  def archived? = archived_at.present?
  def for_contractor? = contractor_id.present?
  # Shared with the people on the contractor's contracts, right now.
  def shared? = for_contractor? && shared_with_contractor && !archived?
  def received? = source_list_id.present?

  # The key in this list's sign-up page address, cocoscout.com/m/K7M2P
  # (FollowerSignup): a key from ShortKeyService, like /s/, /c/, and /f/
  # (Tim, 2026-12-07). It is made the first time the address is needed and
  # kept from then on, so only a list that has a page uses one. Two requests
  # at once end up with the same key: the first one written stays.
  #
  # signup_key is the key of the address before that, /follow/<ten
  # characters>. Nothing writes it any more; it is read so an address already
  # printed or posted still opens the page (FollowerSignup.moved_list_for).
  def short_code!
    return short_code if short_code.present?

    code = ShortKeyService.generate(type: :mailing_list)
    self.class.transaction(requires_new: true) { self.class.where(id: id, short_code: nil).update_all(short_code: code) }
    self.short_code = self.class.where(id: id).pick(:short_code)
    clear_attribute_change(:short_code)
    short_code
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # The organization's main list, made the first time it's needed.
  def self.main_for!(organization)
    organization.mailing_lists.find_by(kind: "main") || organization.mailing_lists.create!(kind: "main", name: organization.name)
  rescue ActiveRecord::RecordNotUnique
    organization.mailing_lists.find_by!(kind: "main")
  end

  # The words on its box at checkout.
  def box_words
    return checkout_words if checkout_words.present?
    usual_words
  end

  # What a contractor's box says until someone writes other words (Tim,
  # 2026-12-07: "Send me news about upcoming producer name shows").
  def self.contractor_words(name) = "Send me news about upcoming #{name} shows"

  # What its box says until someone writes other words. A contractor's box
  # names the contractor (Tim, 2026-12-06).
  def usual_words
    return organization.ticketing_profile&.follow_main_words.presence || "Send me news from #{organization.name}" if main?
    return self.class.contractor_words(contractor_display_name) if for_contractor? && contractor

    "Send me news about #{name}"
  end

  # Who a contractor's box names: the contractor's own organization once a
  # contract is connected to one, else the contractor.
  def contractor_display_name
    return nil unless contractor

    @contractor_display_name ||= ContractMailingLists.contractor_organization(self)&.name || contractor.name
  end

  # A production's contractors' lists, through its live contracts, whether
  # their boxes are offered or switched off (the seller's Checkout boxes).
  def self.contract_lists(production)
    contractors = Contract.where(organization_id: production.organization_id, production_id: production.id, status: "active").select(:contractor_id)
    production.organization.contractor_boxes.active.where(kind: "group", source_list_id: nil, contractor_id: contractors).order(:name)
  end

  # Whether a contractor's box is on a production's checkout: a live
  # contract for it with the seller's switch on, and the contractor's own
  # switch on.
  def offered_on?(production)
    for_contractor? && contractor_offers && !archived? &&
      Contract.where(organization_id: organization_id, production_id: production.id, contractor_id: contractor_id,
                     status: "active", offers_mailing_list: true).exists?
  end

  # The productions a contractor's list collects from by itself: every one
  # that contractor has under a live contract here.
  def self.contract_production_ids(contractor_id)
    Contract.where(contractor_id: contractor_id, status: "active").where.not(production_id: nil).distinct.pluck(:production_id)
  end

  def contract_productions
    return Production.none unless for_contractor?

    organization.productions.where(id: self.class.contract_production_ids(contractor_id)).order(:name)
  end

  # The lists whose boxes a production's checkout shows: the main list
  # first, then the production's own (Tim, 2026-11-17): a contractor's list
  # (it comes from the contract), then the lists chosen for this production.
  # A contractor's box needs both switches on: the contract's and the
  # contractor's own (ContractMailingLists).
  def self.for_checkout(production)
    organization = production.organization
    contractors = Contract.where(organization_id: organization.id, production_id: production.id, status: "active", offers_mailing_list: true)
                          .select(:contractor_id)
    from_contract = organization.contractor_boxes.active.where(kind: "group", source_list_id: nil, contractor_id: contractors, contractor_offers: true)
                                .order(:name).to_a
    chosen = organization.mailing_lists.active.where(kind: "group", source_list_id: nil)
                         .where(id: MailingListProduction.where(production_id: production.id).select(:mailing_list_id)).order(:name).to_a
    [ main_for!(organization) ] + from_contract + chosen
  end

  # The lists whose boxes a course's sign-up page shows (Newsletters, step 1,
  # item 7): the main list first, then the contractor's when this run is
  # tied to a live contract with both switches on, then the lists chosen
  # for the course's production. The run's own contract decides, so two
  # runs under two contracts each offer their own contractor's box. The
  # contractor is the course's producer, whoever teaches it.
  def self.for_course(offering)
    production = offering.production
    organization = production.organization
    contract = offering.contract
    from_contract = if contract&.status_active? && contract.offers_mailing_list && contract.contractor_id
      organization.contractor_boxes.active.where(kind: "group", source_list_id: nil, contractor_id: contract.contractor_id, contractor_offers: true)
                  .order(:name).to_a
    else
      []
    end
    chosen = organization.mailing_lists.active.where(kind: "group", source_list_id: nil)
                         .where(id: MailingListProduction.where(production_id: production.id).select(:mailing_list_id)).order(:name).to_a
    [ main_for!(organization) ] + from_contract + chosen
  end

  # A course run's contractor's list, offered or switched off: the row on
  # the course's page.
  def self.course_contract_list(offering)
    contract = offering.contract
    return nil unless contract&.status_active? && contract.contractor_id

    offering.production.organization.contractor_boxes.active.where(kind: "group", source_list_id: nil, contractor_id: contract.contractor_id)
            .order(:created_at, :id).first
  end

  # Whether a contractor's box is on a course run's sign-up page.
  def offered_on_course?(offering)
    contract = offering.contract
    for_contractor? && contractor_offers && !archived? && contract.present? && contract.status_active? &&
      contract.offers_mailing_list && contract.contractor_id == contractor_id
  end

  private

  def contractor_is_this_organizations
    return if contractor.nil? || organization.nil?

    errors.add(:contractor, "isn't one of this organization's") unless contractor.organization_id == organization_id
  end

  # A contractor's box holds one line of plain words, with no link.
  def contractors_words_fit
    return unless for_contractor? && will_save_change_to_checkout_words? && checkout_words.present?

    problem = ContractMailingLists.words_problem(checkout_words)
    errors.add(:checkout_words, problem) if problem
  end
end
