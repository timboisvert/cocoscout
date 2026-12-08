# frozen_string_literal: true

# The courses another organization runs with this one under a contract
# (Tim, 2026-12-06, looking at Dan Feltey's Card Magic for Beginners: "It's
# a course, right? So it shouldn't be showing anything related to tickets",
# and Courses "should show that course"). The other organization takes the
# registrations; the contractor's organization reads, in its own Courses:
# each run's sessions, how many have registered, who they are, and where
# the registration page is.
#
# A course under contract is a contract whose production on the sender's
# side is a course: its runs are CourseOfferings with that contract. Its
# class sessions are in the contractor's production as dates, like any
# connected contract's (LinkedDates), which is why Ticketing listed it as
# dates someone else sells.
#
# Who has registered is shared the way ticket sales are: only while the
# contract shares its sales (contracts.shares_ticket_sales).
class CoursesWithYou
  # One run of the course, for a list or its own page.
  Run = Data.define(:offering, :contract, :sessions, :registered, :shared) do
    def capacity = offering.capacity
    def upcoming? = sessions.any? { |session| session.date_and_time > Time.current }
    def first_at = sessions.first&.date_and_time
    def last_at = sessions.last&.date_and_time

    # "0 of 12 registered", "4 registered", or nil when it isn't shared.
    def registered_words
      return nil unless shared

      capacity.to_i.positive? ? "#{registered} of #{capacity} registered" : "#{registered} registered"
    end

    # Where registration stands, in a few words.
    def status_words
      if offering.cancelled? then "Cancelled"
      elsif offering.completed? || offering.archived? then "Finished"
      elsif offering.accepting_registrations? then "Registration open"
      elsif offering.full? then "Full"
      elsif offering.open? && offering.opens_at && Time.current < offering.opens_at then "Registration opens #{offering.opens_at.strftime('%b %-d')}"
      else "Registration closed"
      end
    end
  end

  RUN_STATUSES = %w[open closed completed archived cancelled].freeze

  # The contracts written with this organization that are for a course.
  def self.contracts(organization)
    OpenSections.contracts_with(organization).where.not(status: "draft")
                .where(id: CourseOffering.where.not(contract_id: nil).select(:contract_id))
  end

  def self.any?(organization) = organization.present? && contracts(organization).exists?

  # The ones this person reads there: every one for the organization's
  # managers, the ones they are on for anyone else (ContractToDos.contracts_in).
  def self.contracts_for(user, organization)
    contracts(organization).where(id: ContractToDos.contracts_in(user, organization).select(:id))
  end

  def self.course_contract?(contract)
    contract.present? && CourseOffering.where(contract_id: contract.id).exists?
  end

  # A production of the contractor's that holds a course contract's
  # sessions: nobody sells tickets for it.
  def self.course_production?(production)
    ContractConnection.connected.where(linked_production_id: production.id)
                      .where(contract_id: CourseOffering.where.not(contract_id: nil).select(:contract_id)).exists?
  end

  # A contract's runs, the ones still to come first (soonest first), then
  # the ones that have been, newest first. Drafts aren't the contractor's to see.
  def self.runs(contract)
    offerings = CourseOffering.where(contract_id: contract.id, status: RUN_STATUSES).includes(:production, :course_registrations).to_a
    runs = offerings.map { |offering| run(offering, contract) }
    coming, been = runs.partition(&:upcoming?)
    coming.sort_by { |row| row.first_at } + been.sort_by { |row| row.last_at || row.offering.created_at }.reverse
  end

  def self.run(offering, contract = offering.contract)
    Run.new(offering: offering, contract: contract, sessions: offering.sessions.includes(:location, :location_space).to_a,
            registered: offering.confirmed_registrations_count, shared: contract.shares_ticket_sales == true)
  end

  # The people registered for a run, by name, for the page of a run whose
  # contract shares its sales. An instructor already sees them on My
  # Courses; no contact details here.
  def self.students(run)
    return [] unless run.shared

    run.offering.course_registrations.where(status: :confirmed).includes(:person).order(:registered_at).filter_map(&:person)
  end
end
