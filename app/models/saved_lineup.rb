# frozen_string_literal: true

# A running order (or a list of roles) an organization keeps to use again on
# another production: its names, in order, with who can fill each one. It's a
# copy, so changing the production it came from doesn't change it.
class SavedLineup < ApplicationRecord
  belongs_to :organization

  normalizes :name, with: ->(name) { name.to_s.squish }
  validates :name, presence: { message: "is needed" }, length: { maximum: 80 }

  scope :by_name, -> { order(Arel.sql("lower(saved_lineups.name)")) }

  # Saving under a name that's taken replaces that one.
  def self.keep!(production, name)
    lineup = production.organization.saved_lineups.where(act_based: production.act_based?).find_by("lower(name) = ?", name.to_s.squish.downcase) ||
             production.organization.saved_lineups.new(act_based: production.act_based?)
    lineup.update!(name: name, items: production.roles.includes(:role_eligibilities, :role_casting_labels).map { |role| item(role) })
    lineup
  end

  def self.item(role)
    rule, ids = role.fill_key
    { "name" => role.name, "kind" => role.lineup_kind, "quantity" => role.quantity, "fill" => rule, "ids" => ids }
  end

  # Add it to the end of the production's own order. Nothing already there
  # changes, and a list of roles skips a name it already has. Returns how
  # many were added.
  def add_to!(production)
    here = production.roles.reload.to_a
    had = here.map { |role| role.name.downcase }
    position = here.size - 1
    transaction do
      here.each_with_index { |role, index| role.update_columns(position: index) }
      items.count do |item|
        next false if !act_based? && had.include?(item["name"].downcase)
        next false if item["kind"] == "show_role" && production.roles.standing.exists?([ "lower(roles.name) = ?", item["name"].downcase ])

        role = production.roles.new(name: item["name"], quantity: item["quantity"], position: position += 1, lineup_kind: act_based? ? item["kind"] : "role")
        # What was deleted since it was saved is left out.
        ids = item["fill"] == RoleFill::DOES ? organization.casting_labels.does.where(id: item["ids"]).ids : Person.where(id: item["ids"]).ids
        role.set_fill(ids.any? ? item["fill"] : RoleFill::ANYONE, label_ids: ids, person_ids: ids)
        role.save!
      end
    end
  end

  def acts = items.reject { |item| item["kind"] == "break" }
end
