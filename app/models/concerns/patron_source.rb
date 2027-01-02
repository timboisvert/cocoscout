# frozen_string_literal: true

# A record that holds a buyer's details (an order, a membership, a gift, a
# registration ...) and so belongs to a patron (the 1.7 plan's §3). Once the
# record counts (Patrons::SOURCES says when) it is attached, here and again
# each night for the ones settled without callbacks.
module PatronSource
  extend ActiveSupport::Concern

  included do
    belongs_to :patron, optional: true
    after_commit :attach_patron, on: %i[create update], if: -> { patron_id.nil? }
  end

  private

  def attach_patron
    Patrons.attach_record!(self)
  rescue StandardError => e
    # A patron is never a reason for a sale to fail.
    Rails.error.report(e, handled: true, context: { patron_source: self.class.name, id: id })
  end
end
