# frozen_string_literal: true

# Who sets a run's dates (Tim, 2026-12-10: "if the dates are managed by a
# contract, you shouldn't necessarily be able to add sessions there").
#
#   :own       the organization set the run up itself and adds its sessions
#              on the run's settings.
#   :contract  the run is under one of this organization's contracts: its
#              sessions are the dates booked on the contract, and they are
#              added, moved, and removed there.
#   :followed  the sessions follow dates booked on another organization's
#              contract (LinkedDates): that organization moves and cancels
#              them, and changes are requested in Contracts.
class CourseSessionDates
  Manager = Data.define(:kind, :name, :contract) do
    def own? = kind == :own
    def contract? = kind == :contract
    def followed? = kind == :followed
  end

  def self.manager(offering, sessions = nil)
    contract = offering.contract
    return Manager.new(kind: :contract, name: contract.contractor_name.presence || "the contractor", contract: contract) if contract

    sessions ||= offering.sessions.includes(linked_show: [ :space_rental, { production: :organization } ]).to_a
    followed = sessions.find { |show| show.follows_contract? && !show.released_from_contract? }
    return Manager.new(kind: :own, name: nil, contract: nil) unless followed

    Manager.new(kind: :followed, name: followed.followed_organization&.name.presence || "the organization they are booked with",
                contract: followed.linked_show&.space_rental&.contract)
  end

  # Whether one session's day, time, and place are a contract's to set: the
  # run is under a contract, the session is one of a contract's booked
  # dates, or it follows another organization's date.
  def self.locked?(offering, show, dates = manager(offering))
    dates.contract? || show.space_rental_id.present? || (show.follows_contract? && !show.released_from_contract?)
  end
end
