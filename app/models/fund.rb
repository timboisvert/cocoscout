# frozen_string_literal: true

# Money given for a purpose (1.6, Nonprofits): a donor's or a grant's
# restriction, by name. Everything not given for a purpose is General,
# which is no row: a line in the books with no fund is General's.
#
# A fund's money is the income and spending lines that carry it
# (journal_lines.fund_id, FundBalances). A campaign puts its donations in
# its fund by itself; money recorded by hand names one.
class Fund < ApplicationRecord
  KINDS = { "donor" => "Restricted by donors", "grant" => "Restricted by a grant" }.freeze
  GENERAL = "General"

  belongs_to :organization
  has_many :donation_campaigns, dependent: :nullify

  normalizes :name, with: ->(n) { n.to_s.squish }
  normalizes :description, with: ->(d) { d.to_s.squish.presence }

  validates :name, presence: true, length: { maximum: 60 },
                   uniqueness: { scope: :organization_id, case_sensitive: false, message: "is already a fund" }
  validates :name, exclusion: { in: [ GENERAL, GENERAL.downcase ], message: "is the fund for everything not given for a purpose" }
  validates :kind, inclusion: { in: KINDS.keys }
  validates :description, length: { maximum: 140 }

  scope :active, -> { where(archived_at: nil) }
  scope :by_name, -> { order(Arel.sql("lower(name)")) }

  def archived? = archived_at.present?
  def kind_words = KINDS.fetch(kind)

  # "New lighting rig, restricted by donors", for a campaign's page.
  def words = "#{name}, #{kind_words.downcase}"

  # "Spring production; to be spent by June 30, 2027"
  def description_words
    [ description, (spend_by && "to be spent by #{spend_by.strftime('%B %-d, %Y')}") ].compact.join("; ").presence
  end

  # Whether any line in the books or any donation names it: such a fund is
  # put away, never removed.
  def used?
    JournalLine.where(organization_id: organization_id, fund_id: id).exists? ||
      TicketDonation.where(fund_id: id).exists? || MoneyRecord.where(fund_id: id).exists? || donation_campaigns.exists?
  end
end
