# frozen_string_literal: true

# Someone on a contract besides the contractor (docs/contract_people_plan.md,
# Tim 2026-10-17): the people a contractor brings. They get the contractor's
# visibility (the contract, its ticket sales, its dates, comps) and nothing
# more: the Contractor stays the one party that signs and is paid, and
# nobody becomes a contract administrator by being added. Once the contract
# lives in the contractor's organization they are a viewer of its production
# there (ContractLanding.add_viewers!; Tim, 2026-11-30), and read the
# contract there, not on My.
class ContractPerson < ApplicationRecord
  belongs_to :contract
  belongs_to :person
  belongs_to :added_by, class_name: "User", optional: true

  validates :person_id, uniqueness: { scope: :contract_id }

  after_create_commit -> { ContractLanding.add_viewers!(contract) }
end
