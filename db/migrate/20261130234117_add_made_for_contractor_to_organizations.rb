# frozen_string_literal: true

# An organization made for a contractor who ran none (ContractLanding; Tim,
# 2026-11-30: "why don't we just create the organization for them"). When it
# was made, and when its owner first opened it: until then, their next
# sign-in opens its first-visit page, once.
class AddMadeForContractorToOrganizations < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :made_for_contractor_at, :datetime
    add_column :organizations, :first_opened_at, :datetime
  end
end
