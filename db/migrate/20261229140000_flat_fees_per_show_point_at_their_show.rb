# frozen_string_literal: true

# A flat fee per show makes one payment for each show, due on its date, but
# those payments were never linked to their shows (Contract#link_payments_to_shows
# only linked per-event and revenue-share deals). The ones still pending
# are linked here, each to its contract's show on the day it is due.
class FlatFeesPerShowPointAtTheirShow < ActiveRecord::Migration[8.1]
  def up
    ContractPayment.where(status: "pending", show_id: nil).where.not(due_date: nil).includes(:contract).find_each do |payment|
      contract = payment.contract
      next unless contract && contract.draft_payment_structure == "flat_fee" && contract.flat_fee_basis == "per_show"

      taken = contract.contract_payments.where.not(show_id: nil).pluck(:show_id)
      show = contract.contract_shows.where(canceled: [ false, nil ]).where.not(id: taken).order(:date_and_time)
                     .find { |one| one.date_and_time&.to_date == payment.due_date }
      payment.update_column(:show_id, show.id) if show
    end
  end

  def down; end
end
