# frozen_string_literal: true

module Sales
  # Every night: anything commission missed, the check against CocoScout's
  # ledger, and the months whose 5th has come closed.
  class CommissionNightlyJob < ApplicationJob
    queue_as :background

    def perform
      CommissionCheck.run!
      SalesRep.find_each { |rep| CommissionMonth.close_due!(rep) }
    end
  end
end
