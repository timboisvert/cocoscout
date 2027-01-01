# frozen_string_literal: true

# One of an organization's own perks for its members (the 1.7 plan's §7,
# "How perks are managed"): words it writes once, on Memberships → Perks,
# and checks off on each level. They're listed on the members page and are
# the organization's to honor; CocoScout carries out only its own fixed
# list (TicketMembershipLevel::PERKS).
class TicketMembershipPerk < ApplicationRecord
  belongs_to :organization
  has_many :level_perks, class_name: "TicketMembershipLevelPerk", dependent: :destroy
  has_many :levels, through: :level_perks

  normalizes :name, with: ->(name) { name.to_s.squish }

  validates :name, length: { maximum: 200 }
  validate :named, :one_of_a_name

  scope :in_order, -> { order(:position, :id) }

  private

  def named
    errors.add(:base, "Enter the perk, in your words.") if name.blank?
  end

  def one_of_a_name
    return if name.blank?

    taken = organization.ticket_membership_perks.where("LOWER(name) = ?", name.downcase).where.not(id: id).exists?
    errors.add(:base, "#{name} is already on your list of perks.") if taken
  end
end
