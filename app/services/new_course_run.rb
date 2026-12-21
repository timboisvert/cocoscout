# frozen_string_literal: true

# The window that starts a course, or another run of one (the courses
# refresh, Tim 2026-12-21: one window in place of the six-step set-up). It
# asks which course, whether the run is on a contract, who teaches and what
# they are paid, when it meets, and how it is priced, makes a draft, and the
# draft's page takes it from there: everything else is in the run's Settings,
# and nobody can register until "Open registration".
#
# Another run of a course uses its course's instructors, pay, price, and
# seats (CourseInstructors, CourseSetup). On a contract the sessions are the
# contract's dates and the contract decides the pay.
class NewCourseRun
  SESSIONS_MOST = 52

  attr_reader :errors, :values, :user, :organization

  def initialize(user, organization, course_id: nil)
    @user = user
    @organization = organization
    @errors = []
    @values = {}
    @values[:course] = course_id.to_s if course_id.present? && courses.any? { |one| one.id.to_s == course_id.to_s }
  end

  # The courses a run can be added to: those with a run already.
  def courses
    @courses ||= organization.productions.courses.includes(:course_offerings).select { |one| one.course_offerings.any? }.sort_by { |one| one.name.to_s.downcase }
  end

  def course
    courses.find { |one| one.id.to_s == values[:course].to_s }
  end

  # Scheduling on a contract is Pro, and for people with a role in the organization.
  def contracts
    @contracts ||= if organization.on_paid_plan? && user.organization_roles.where(organization: organization).exists?
      organization.contracts.status_active.order(:contractor_name).to_a
    else
      []
    end
  end

  # The contract's dates still to come that are no run's sessions yet.
  def contract_dates(contract)
    contract.contract_shows.where(course_offering_id: nil).where(date_and_time: Time.current..).includes(:location).order(:date_and_time).to_a
  end

  # The contract whose terms price its run Pay what you can, whatever
  # Courses settings say.
  def pay_what_you_can_contract?(contract)
    ContractTicketsAnswer.way_of(contract.draft_ticketing || {})[:pricing] == "pay_what_you_can"
  end

  def pay_what_you_can? = organization.course_pwyc_enabled?

  def locations
    @locations ||= organization.locations.pickable(values[:location_id]).order(:name).to_a
  end

  def value(key, default = nil) = @values.key?(key) ? @values[key] : default

  # The draft run, or nil with errors saying what is missing.
  def create(params)
    @values = params.to_h.symbolize_keys
    @errors = []
    production = course
    contract = contracts.find { |one| one.id.to_s == values[:contract_id].to_s } if values[:source] == "contract"

    title = production ? nil : values[:title].to_s.strip.first(120)
    fail!("Enter the course's name.") if production.nil? && title.blank?
    fail!("Choose the contract this run is on.") if values[:source] == "contract" && contract.nil?

    dates = contract ? contract_dates(contract).select { |date| Array(values[:show_ids]).map(&:to_s).include?(date.id.to_s) } : []
    fail!("Choose at least one of the contract's dates.") if contract && dates.empty?
    sessions = values[:source] == "contract" ? [] : sessions_from_form

    instructor = organization_person(values[:instructor_id]) unless production
    pay = production || contract ? nil : pay_from_form
    pricing = production ? nil : pricing_from_form(contract)
    seats = values[:seats].to_s.strip
    fail!("Enter how many seats the course has, or leave it empty for no limit.") if production.nil? && seats.present? && seats.to_i < 1
    return nil if errors.any?

    run = nil
    CourseOffering.transaction do
      production ||= course_production(contract, title)
      latest = production.course_offerings.max_by(&:created_at)
      setup = production.course_setup
      run = production.course_offerings.create!(
        title: latest&.title || title, subtitle: latest&.subtitle, description: latest&.description.to_s.presence,
        price_cents: setup ? setup.price_cents : pricing[:price_cents], pricing: setup ? setup.pricing : pricing[:way],
        currency: latest&.currency || "usd", capacity: setup ? setup.capacity : seats.presence&.to_i,
        status: :draft, contract: contract, created_by_user: user,
        instructor_on_team: instructor.present? && values[:instructor_on_team] == "1",
        listed_in_directory: latest ? latest.listed_in_directory : true
      )
      sessions!(run, contract, dates, sessions)
      run.update!(closes_at: run.sessions.minimum(:date_and_time))

      first_run = setup.nil?
      CourseSetup.adopt_run!(run)
      if first_run && pricing[:way] == "pay_what_you_can"
        CoursePricingWay.apply!(CourseSetup.find_by!(production_id: production.id), CoursePricingWay::Choice.new(minimum_cents: pricing[:price_cents], amounts: nil, another: nil))
        run.reload
      end

      if first_run
        instructor!(run, instructor, pay) if instructor
        CourseInstructors.adopt_run!(run)
      else
        CourseInstructors.copy_to_run!(run)
      end
      teaching!(run)
      team!(run, production)
    end
    run
  rescue ActiveRecord::RecordInvalid => e
    fail!(e.record.errors.full_messages.to_sentence)
  end

  private

  def fail!(words)
    @errors << words
    nil
  end

  def organization_person(id)
    return nil if id.blank?

    person = Person.find_by(id: id)
    fail!("Choose who teaches from the list.") unless person
    person
  end

  # { payout_type:, payout_percentage:, payout_cents: }, as the run's Money reads it.
  def pay_from_form
    kind = %w[percentage flat].include?(values[:pay]) ? values[:pay] : "none"
    pay = CourseInstructors.pay_from_form(kind, kind == "percentage" ? values[:pay_share] : values[:pay_amount])
    fail!("Enter a share between 1 and 100 percent.") if kind == "percentage" && !pay[:payout_percentage].to_f.between?(0.01, 100)
    fail!("Enter the amount the instructor is paid for a run.") if kind == "flat" && pay[:payout_cents].to_i <= 0
    pay
  end

  # { way:, price_cents: }: a fixed price ($0 is a price), or Pay what you
  # can with its minimum (none unless the contract names one).
  def pricing_from_form(contract)
    if contract && pay_what_you_can_contract?(contract)
      return { way: "pay_what_you_can", price_cents: ContractTicketsAnswer.way_of(contract.draft_ticketing || {})[:minimum_cents].to_i }
    end
    if values[:pricing] == "pay_what_you_can"
      fail!("Your Courses settings don't allow Pay what you can. Switch it on in Courses settings, Fees.") unless pay_what_you_can?
      return { way: "pay_what_you_can", price_cents: 0 }
    end

    price = values[:price].to_s.strip.delete("$,")
    fail!("Enter a price. Enter 0 for a course that costs nothing.") if price.blank? || !price.match?(/\A\d+(\.\d{1,2})?\z/)
    { way: "fixed", price_cents: (price.to_d * 100).round.to_i }
  end

  # The times of the sessions entered: the first, then one each week.
  def sessions_from_form
    day = begin
      Date.iso8601(values[:starts_on].to_s)
    rescue ArgumentError
      nil
    end
    clock = values[:starts_at].to_s.match(/\A(\d{1,2}):(\d{2})\z/)
    count = values[:sessions].to_s.strip.presence || "1"
    minutes = values[:minutes].to_s.strip.presence || "60"
    fail!("Choose the day of the first session.") unless day
    fail!("Enter the time the sessions start.") unless clock
    fail!("Enter how many sessions the course has, from 1 to #{SESSIONS_MOST}.") unless count.match?(/\A\d+\z/) && count.to_i.between?(1, SESSIONS_MOST)
    fail!("Enter how long a session is, in minutes.") unless minutes.match?(/\A\d+\z/) && minutes.to_i.between?(5, 1440)
    fail!("Choose where it meets.") unless values[:location_id] == "online" || locations.any? { |one| one.id.to_s == values[:location_id].to_s }
    return [] unless day && clock && errors.empty?

    Time.use_zone(organization.time_zone.presence || Time.zone) do
      Array.new(count.to_i) { |week| { at: Time.zone.local(day.year, day.month, day.day, clock[1].to_i, clock[2].to_i) + week.weeks, minutes: minutes.to_i } }
    end
  end

  # The course's production. The first course scheduled on a contract takes
  # over the contract's own production; any other is new.
  def course_production(contract, title)
    if contract&.production && contract.production.production_type != "course"
      contract.production.update!(name: title, production_type: :course, casting_source: :talent_pool, casting_setup_completed: true)
      contract.production
    else
      organization.productions.create!(name: title, production_type: :course, casting_source: :talent_pool, casting_setup_completed: true)
    end
  end

  def sessions!(run, contract, dates, sessions)
    if contract
      dates.each { |date| date.update!(production: run.production, event_type: "class", course_offering: run) }
    else
      online = values[:location_id] == "online"
      location = online ? nil : locations.find { |one| one.id.to_s == values[:location_id].to_s }
      sessions.each do |session|
        run.production.shows.create!(date_and_time: session[:at], duration_minutes: session[:minutes], event_type: "class", course_offering: run,
                                     location_id: location&.id, is_online: online)
      end
    end
  end

  def instructor!(run, person, pay)
    person.organizations << organization unless person.organizations.include?(organization)
    pool = run.production.talent_pool || run.production.create_talent_pool!
    pool.people << person unless pool.people.exists?(person.id)
    run.course_offering_instructors.create!(person: person, position: 0, **(pay || {}))
    run.update!(instructor_person: person, instructor_name: person.name)
  end

  # The run's instructors hold the Instructor role on each of its sessions.
  def teaching!(run)
    role = run.production.roles.find_by(name: "Instructor")
    return unless role

    run.instructor_people.each do |person|
      run.sessions.each { |show| ShowPersonRoleAssignment.find_or_create_by!(show: show, role: role, assignable: person) }
    end
  end

  # Whoever starts the course is on its team, and its instructor when that was ticked.
  def team!(run, production)
    users = [ user ]
    users += run.instructor_people.filter_map(&:user) if run.instructor_on_team
    users.uniq.each do |one|
      ProductionPermission.find_or_create_by!(user: one, production: production) { |permission| permission.role = "manager" }
      ProductionNotificationSetting.find_or_create_by!(user: one, production: production) { |setting| setting.enabled = true }
    end
  end
end
