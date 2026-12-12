# frozen_string_literal: true

require "rails_helper"

# The contractor's side is notified when the organization moves, cancels,
# removes, or brings back a date on a signed contract (Tim, 2026-12-11), one
# notification a batch, and never about a change that isn't news to them.
RSpec.describe ContractDateNotices do
  include ActiveJob::TestHelper

  let!(:owner) { create(:user) }
  let!(:owner_person) { create(:person, user: owner) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "The Parlor Room") }
  let!(:user) { create(:user) }
  let!(:person) { create(:person, user: user) }
  let!(:contractor) { create(:contractor, organization: org, person: person) }
  let!(:production) { create(:production, organization: org, production_type: "third_party", name: "Improv Night") }
  let!(:contract) do
    create(:contract, :active, organization: org, production: production, contractor: contractor,
                               contractor_name: "Thea", contractor_email: contractor.email)
  end
  let!(:location) { create(:location, organization: org) }
  let(:friday) { (Date.current + 14).next_occurring(:friday) }
  let(:night) { friday.in_time_zone.change(hour: 20) }
  let!(:rental) { create(:space_rental, contract: contract, location: location, starts_at: night, ends_at: night + 2.hours) }
  let!(:show) { production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }

  # Each change below is its own request, as a manager makes it.
  def as_owner
    Current.reset
    Current.session = Session.create!(user: owner)
    yield
  ensure
    Current.reset
  end

  def send_batches!
    ContractDateNotice.pending.distinct.pluck(:batch).each { |batch| described_class.deliver_batch(batch) }
  end

  def notices_for(someone) = someone.notifications.where(kind: "contract_dates_changed")
  def move(date, to)
    ContractDateChanges.move!(contract: contract, rental: date.space_rental, starts_at: to, ends_at: to + 2.hours)
    date.reload
  end

  def moment(time) = "#{time.strftime('%a %b %-d')} at #{time.strftime('%-l:%M %p')}"

  def second_date(at)
    second_rental = create(:space_rental, contract: contract, location: location, starts_at: at, ends_at: at + 2.hours)
    production.shows.create!(date_and_time: at, duration_minutes: 120, location: location, space_rental: second_rental)
  end

  it "notifies the contractor when the organization moves a date, though nobody is cast in it" do
    as_owner { move(show, night + 1.hour) }
    expect(enqueued_jobs.map { |j| j["job_class"] }).to include("ContractDateNoticesJob")

    expect { send_batches! }.to change { notices_for(user).count }.by(1)
    notification = notices_for(user).last
    expect(notification.title).to eq("The Parlor Room moved #{moment(night)} to 9:00 PM, on the contract for Improv Night")
    expect(notification.category).to eq("contracts")
    expect(notification.path).to be_nil # it opens its own words
    expect(notification.body).to include("Moved #{moment(night)} to 9:00 PM")
    expect(notification.body).to include("/my/contracts/#{contract.id}")
    expect(notification.digest).to be(false)
  end

  it "sends each batch once" do
    as_owner { move(show, night + 1.hour) }
    send_batches!
    expect { send_batches! }.not_to(change { notices_for(user).count })
  end

  it "notifies the contract people with a login too, and never the person who made the change" do
    helper_user = create(:user)
    helper = create(:person, user: helper_user)
    no_login = create(:person)
    contract.contract_people.create!(person: helper)
    contract.contract_people.create!(person: no_login)
    contract.contract_people.create!(person: owner_person)

    as_owner { show.update!(canceled: true) }
    send_batches!

    expect(notices_for(user).last.title).to eq("The Parlor Room canceled #{moment(night)}, on the contract for Improv Night")
    expect(notices_for(helper_user).count).to eq(1)
    expect(notices_for(owner)).to be_empty
  end

  it "puts all of one request's changes in one notification" do
    saturday = second_date(night + 1.day)
    sunday = second_date(night + 2.days)

    as_owner do
      move(show, night + 1.day + 30.minutes)
      saturday.update!(canceled: true)
      sunday.destroy!
    end
    send_batches!

    expect(notices_for(user).count).to eq(1)
    title = notices_for(user).last.title
    expect(title).to eq("The Parlor Room moved #{moment(night)} to #{moment(night + 1.day + 30.minutes)}, " \
                        "canceled #{moment(night + 1.day)}, and removed #{moment(night + 2.days)}, on the contract for Improv Night")
  end

  it "says how many dates changed when there are more than three, and lists every one on its page" do
    shows = [ show ] + (1..3).map { |i| second_date(night + i.days) }
    as_owner { shows.each { |s| move(s, s.date_and_time + 30.minutes) } }
    send_batches!

    notification = notices_for(user).last
    expect(notification.title).to eq("The Parlor Room changed 4 dates on the contract for Improv Night")
    expect(Nokogiri::HTML(notification.body).css("li").size).to eq(4)
  end

  it "tells a date moved twice in one go from where it was to where it ended up" do
    as_owner do
      move(show, night + 1.hour)
      move(show, night + 2.hours)
    end
    send_batches!
    expect(notices_for(user).last.title).to start_with("The Parlor Room moved #{moment(night)} to 10:00 PM")
  end

  it "tells nothing about a date moved and moved back in one go" do
    as_owner do
      move(show, night + 1.hour)
      move(show, night)
    end
    send_batches!
    expect(notices_for(user)).to be_empty
  end

  it "tells a date moved and then canceled in one go as canceled, at the time it had" do
    as_owner do
      move(show, night + 1.hour)
      show.update!(canceled: true)
    end
    send_batches!
    expect(notices_for(user).last.title).to eq("The Parlor Room canceled #{moment(night)}, on the contract for Improv Night")
  end

  it "tells a canceled date brought back later" do
    as_owner { show.update!(canceled: true) }
    send_batches!
    as_owner { show.update!(canceled: false) }
    send_batches!
    expect(notices_for(user).order(:created_at).last.title).to eq("The Parlor Room brought back #{moment(night)}, on the contract for Improv Night")
  end

  it "says nothing more when a canceled date is taken away" do
    as_owner { show.update!(canceled: true) }
    send_batches!
    as_owner { show.destroy! }
    send_batches!
    expect(notices_for(user).count).to eq(1)
  end

  it "tells nothing about a date in the past" do
    past = second_date(2.days.ago.change(hour: 20))
    as_owner { move(past, past.date_and_time + 1.hour) }
    send_batches!
    expect(notices_for(user)).to be_empty
  end

  it "tells nothing on a contract that isn't signed and running" do
    contract.update_columns(status: "draft")
    as_owner { move(show, night + 1.hour) }
    send_batches!
    expect(notices_for(user)).to be_empty
  end

  it "tells nothing about a date that isn't on a contract" do
    loose = production.shows.create!(date_and_time: night + 3.days, duration_minutes: 60, location: location)
    as_owner { loose.update!(canceled: true) }
    expect(ContractDateNotice.count).to eq(0)
  end

  it "covers the contract page's own date editing" do
    as_owner { ContractDateChanges.move!(contract: contract, rental: rental, starts_at: night + 1.day, ends_at: night + 1.day + 2.hours) }
    send_batches!
    expect(notices_for(user).last.title).to eq("The Parlor Room moved #{moment(night)} to #{moment(night + 1.day)}, on the contract for Improv Night")
  end

  context "when the change is the one the contractor requested" do
    let!(:helper_user) { create(:user) }

    before do
      contract.contract_people.create!(person: create(:person, user: helper_user))
      org.update!(contract_notification_user_ids: [ owner.id ])
    end

    it "notifies the asker once, as requested, and the others of the change" do
      request = ContractDateRequests.ask!(contract: contract, user: user, show: show, kind: "move", proposed_at: night - 30.minutes)
      as_owner { move(show, night - 30.minutes) }
      send_batches!

      expect(request.reload.status).to eq("done")
      expect(user.notifications.where(kind: "contract_date_request_done").count).to eq(1)
      expect(notices_for(user)).to be_empty
      expect(notices_for(helper_user).last.title).to start_with("The Parlor Room moved #{moment(night)} to 7:30 PM")
    end

    it "still tells the asker about a change their request didn't ask for" do
      ContractDateRequests.ask!(contract: contract, user: user, show: show, kind: "move", proposed_at: night - 30.minutes)
      as_owner { move(show, night + 1.hour) }
      send_batches!

      expect(notices_for(user).last.title).to start_with("The Parlor Room moved #{moment(night)} to 9:00 PM")
    end
  end

  it "covers Cancel or move this date" do
    allow(Stripe::Refund).to receive(:create).and_return(double("refund", id: "re_1"))
    change = org.date_changes.create!(kind: "cancel", show: show, production: production, created_by_user: owner,
                                      scope: "this", show_ids: [ show.id ])
    change.update!(status: "applying", steps: ShowChangePlan::Review.new(change, ShowChangePlan.new(change)).planned_steps)
    as_owner { ShowChangePlan::Apply.call(change.reload, by: owner) }
    send_batches!

    expect(notices_for(user).last.title).to eq("The Parlor Room canceled #{moment(night)}, on the contract for Improv Night")
  end

  it "catches up a batch whose job never ran, in the daily pass" do
    as_owner { show.update!(canceled: true) }
    ContractDateNotice.update_all(created_at: 1.hour.ago)
    described_class.sweep!
    expect(notices_for(user).count).to eq(1)
  end
end
