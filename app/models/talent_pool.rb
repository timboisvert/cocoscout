# frozen_string_literal: true

# A list of people to cast from. Two questions make every kind (1.5.2, Tim,
# 2026-12-16): who is in it, the people you choose or everyone who matches;
# and which productions can use it, any or only the ones you choose.
#
# A production also has a pool of its own (production_id), for the people who
# only do that one. Who a production casts from, all of it together, is
# CastFrom; never work it out from here.
class TalentPool < ApplicationRecord
  belongs_to :organization
  belongs_to :production, optional: true
  has_many :talent_pool_memberships, dependent: :destroy
  # The productions that cast from it, its own production aside.
  has_many :talent_pool_shares, dependent: :destroy
  has_many :shared_productions, through: :talent_pool_shares, source: :production
  # The productions that may, for a pool kept for chosen ones.
  has_many :talent_pool_productions, dependent: :destroy
  has_many :chosen_productions, through: :talent_pool_productions, source: :production
  has_many :people, through: :talent_pool_memberships, source: :member, source_type: "Person"
  has_many :talent_pool_labels, dependent: :destroy
  has_many :casting_labels, through: :talent_pool_labels
  has_many :talent_pool_left_outs, dependent: :destroy
  has_many :left_out_people, through: :talent_pool_left_outs, source: :person
  has_many :person_invitations, dependent: :nullify
  # NOTE: cast_assignment_stages are deleted via Production's before_destroy callback
  # to avoid foreign key constraint issues
  has_many :cast_assignment_stages

  before_validation { self.organization ||= production&.organization }
  # The column from before 1.5.2 still names a single pool until it goes.
  before_destroy { self.class.connection.execute("UPDATE organizations SET organization_talent_pool_id = NULL WHERE organization_talent_pool_id = #{id.to_i}") }
  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, presence: true, length: { maximum: 80 }

  scope :in_use, -> { where(set_aside_at: nil) }
  # The organization's, in place of one production's own.
  scope :across_productions, -> { in_use.where(production_id: nil) }
  # What a production may choose to cast from, its own pool aside.
  scope :open_to, lambda { |production|
    across_productions.where(organization_id: production.organization_id)
                      .merge(where(any_production: true).or(where(id: TalentPoolProduction.where(production_id: production.id).select(:talent_pool_id))))
  }

  def own? = production_id.present?

  # Every production that casts from it.
  def all_productions
    Production.where(id: [ production_id, *talent_pool_shares.pluck(:production_id) ].compact)
  end

  # What it's called wherever it's named: a production's own pool goes by the
  # production.
  def display_name = own? ? production.name : name

  # "the Burlesque performers talent pool", "Burly-Oke's talent pool"
  def in_a_sentence = own? ? "#{production.name}’s talent pool" : "the #{name} talent pool"

  # Kept for these productions and no others; all of them cast from it.
  # Each row is looked for before it's made: create_or_find_by! runs the
  # model's own "already taken" check first, so saving a pool with a
  # production it already had raised (Tim, 2026-12-19, renaming pool 131).
  def keep_for!(productions)
    ids = productions.map(&:id)
    [ talent_pool_productions, talent_pool_shares ].each do |rows|
      rows.where.not(production_id: ids).destroy_all
      productions.each { |production| rows.find_or_create_by!(production: production) }
    end
  end

  # Adds someone by hand. In a pool that fills itself that's putting back
  # someone who was taken out, so it's for people who match.
  def add!(person)
    if fills_itself?
      talent_pool_left_outs.where(person: person).destroy_all
      TalentPoolFill.new(self).call
    else
      talent_pool_memberships.find_or_create_by!(member: person)
    end
    # Someone put in a production's own pool is wanted there.
    ProductionLeftOut.where(production_id: production_id, person: person).destroy_all if own?
  end

  def remove!(person)
    talent_pool_memberships.where(member: person).destroy_all
    talent_pool_left_outs.find_or_create_by!(person: person) if fills_itself?
  end

  # Deleted, and never the people in it. The row stays: for the auditions
  # decided into it, and because a production always has a pool of its own,
  # which is then empty and off the list until someone is added to it again.
  def retire!
    transaction do
      [ talent_pool_memberships, talent_pool_shares, talent_pool_productions, talent_pool_labels, talent_pool_left_outs ].each(&:destroy_all)
      DocumentShare.where(audience_type: "talent_pool", audience_id: id).destroy_all
      person_invitations.update_all(talent_pool_id: nil)
      update!(set_aside_at: Time.current, starts_new_productions: false) unless own?
    end
  end

  # Helper method to get all members
  def members
    talent_pool_memberships.includes(:member).filter_map(&:member)
  end

  # Pending invitations that haven't been accepted yet
  def pending_invitations
    person_invitations.pending
  end
end
