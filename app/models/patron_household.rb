# frozen_string_literal: true

# People who share an address or a membership, grouped by hand. They show
# together on each other's pages, and the household can get one year-end
# letter. Only the organization sees a household; a buyer never does.
class PatronHousehold < ApplicationRecord
  belongs_to :organization
  has_many :patrons, dependent: :nullify, inverse_of: :household

  # "Maya and Jordan Ellis" when they share a last name, else every name.
  def name
    people = patrons.order(:id).map(&:display_name)
    lasts = people.map { |one| one.split.last }
    return people.to_sentence unless people.size > 1 && lasts.uniq.size == 1 && people.all? { |one| one.split.size > 1 }

    "#{people.map { |one| one.split[0..-2].join(' ') }.to_sentence} #{lasts.first}"
  end

  # A household of one is no household.
  def tidy!
    destroy if patrons.count < 2
  end
end
