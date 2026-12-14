# frozen_string_literal: true

# What was paid for a gift certificate, so Books can record its sale (the
# 1.7 plan's "Fix on main first" item 2). paid_cents nil: not recorded yet
# (every certificate issued before this); 0: given away; more: sold for
# that, into the bank or the door cash, on paid_on.
class GiftCertificatesRecordWhatWasPaid < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_gift_certificates, :paid_cents, :integer
    add_column :ticket_gift_certificates, :paid_into, :string
    add_column :ticket_gift_certificates, :paid_on, :date
  end
end
