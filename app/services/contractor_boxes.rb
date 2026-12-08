# frozen_string_literal: true

# The boxes an organization's checkout offers for the contractors whose
# tickets it sells (Tim, 2026-12-07: "it's their list... I don't need to
# have like access to all 40 lists"). The people who tick one follow the
# contractor, in the contractor's own organization, so the seller's side is
# one page of boxes, never a list of people: each contractor's name, what
# the box says, whose checkout it is on, how many have ticked it, and the
# seller's own switch. No names and no addresses.
#
# Each box is a MailingList row with a contractor (ContractMailingLists
# makes one when a contract takes effect).
class ContractorBoxes
  Row = Struct.new(:list, :name, :connected, :words, :productions, :joined, :ours_on, :theirs_on, :live, keyword_init: true) do
    # Whether a buyer can see the box anywhere today.
    def on? = live && ours_on && theirs_on
  end

  def self.lists(organization)
    organization.contractor_boxes.active.where(kind: "group", source_list_id: nil)
  end

  def self.any?(organization)
    organization.present? && lists(organization).exists?
  end

  # One row per contractor, by name.
  def self.rows(organization)
    lists(organization).includes(:contractor, :words_changed_by, :words_changed_by_organization).to_a.map do |list|
      live = live_contracts(list)
      Row.new(list: list, name: list.contractor_display_name, connected: ContractMailingLists.contractor_organization(list).present?,
              words: list.box_words, productions: Production.where(id: live.select(:production_id)).order(:name).to_a,
              joined: SharedFollowers.count(list), ours_on: live.where(offers_mailing_list: true).exists?,
              theirs_on: list.contractor_offers, live: live.exists?)
    end.sort_by { |row| row.name.to_s.downcase }
  end

  # "Your checkout offers 27 contractors' mailing lists. 41 people have
  # joined them.": the one line on the seller's Followers page.
  def self.summary(organization)
    lists = lists(organization).to_a
    { boxes: lists.size, joined: lists.sum { |list| SharedFollowers.count(list) } }
  end

  def self.live_contracts(list)
    Contract.where(organization_id: list.organization_id, contractor_id: list.contractor_id, status: "active").where.not(production_id: nil)
  end
end
