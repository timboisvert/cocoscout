# frozen_string_literal: true

# One entry on one of the organization's two lists about its performers:
# "What they do" (Stand-up, Burlesque) or "Good for" (Family shows). The
# organization's own words, and only its team ever reads them.
class CastingLabel < ApplicationRecord
  DOES = "does"
  GOOD_FOR = "good_for"
  KINDS = [ DOES, GOOD_FOR ].freeze

  # What an organization that hasn't written its own lists chooses from.
  STARTERS = {
    DOES => [ "Acting", "Aerial", "Burlesque", "Clown", "Dance", "Drag", "Host", "Improv", "Magic", "Music", "Stand-up" ],
    GOOD_FOR => [ "Burlesque shows", "Comedy nights", "Corporate events", "Family shows" ]
  }.freeze

  belongs_to :organization
  has_many :person_casting_labels, dependent: :destroy
  has_many :people, through: :person_casting_labels
  has_many :talent_pool_labels, dependent: :destroy
  has_many :talent_pools, through: :talent_pool_labels
  has_many :production_good_fors, dependent: :destroy
  has_many :role_casting_labels, dependent: :destroy

  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :kind, inclusion: { in: KINDS }
  validates :name, presence: true, length: { maximum: 60 },
                   uniqueness: { scope: %i[organization_id kind], case_sensitive: false, message: "is already on the list" }

  scope :does, -> { where(kind: DOES) }
  scope :good_for, -> { where(kind: GOOD_FOR) }
  scope :by_name, -> { order(Arel.sql("lower(casting_labels.name)")) }

  # The names to choose from, in order: the organization's list, or the
  # starters while it has none of that kind.
  def self.choices(organization, kind)
    organization.casting_labels.where(kind: kind).by_name.pluck(:name).presence || STARTERS.fetch(kind)
  end

  # The labels with these names, writing the starter list down the first time
  # one is used. A name that is on neither list is left out.
  def self.named(organization, kind, names)
    wanted = Array(names).map { |name| name.to_s.squish.downcase }.reject(&:blank?).uniq
    return none if wanted.empty?

    start_list!(organization, kind)
    organization.casting_labels.where(kind: kind).where("lower(casting_labels.name) IN (?)", wanted)
  end

  def self.start_list!(organization, kind)
    return if organization.casting_labels.where(kind: kind).exists?

    STARTERS.fetch(kind).each { |name| organization.casting_labels.find_or_create_by!(kind: kind, name: name) }
  end
end
