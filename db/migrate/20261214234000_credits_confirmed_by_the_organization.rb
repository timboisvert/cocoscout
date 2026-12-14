# frozen_string_literal: true

# A credit for a show the performer was cast in on CocoScout names its
# production: the organization confirms it. A production that is deleted
# leaves the credit with the performer, as one of their own. A show the
# performer would rather leave off their credits is remembered on them, so
# it is offered once and not again.
class CreditsConfirmedByTheOrganization < ActiveRecord::Migration[8.1]
  def change
    add_reference :performance_credits, :production, null: true, foreign_key: { on_delete: :nullify }
    add_column :people, :shows_left_off_credits, :bigint, array: true, null: false, default: []
  end
end
