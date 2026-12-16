# frozen_string_literal: true

require "rails_helper"

# Reminders to the rep and superadmins (Tim, 2026-12-16): write to people you
# know before the program starts, then each week's sales emails.
RSpec.describe Sales::Reminders do
  let(:rep) { create(:sales_rep, user: create(:user)) }
  let!(:gmail) { sales_ready(rep) }
  let!(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first) }
  let(:program) { SalesProgram.find_by!(key: "comedy") }

  before { SalesProgram.update_all(starts_on: Date.new(2027, 1, 5)) }
  after { travel_back }

  def morning(*day)
    travel_to Time.zone.local(*day, 9, 0)
    described_class.run!
  end

  def said(kind, to: rep.user) = Notification.where(user: to, kind: kind).order(:id).map(&:title)

  it "reminds both, each working morning of the two weeks before, with the count so far" do
    morning(2026, 12, 18)
    expect(Notification.where(kind: "sales_prime")).to be_empty
    2.times { morning(2026, 12, 21) }
    expect(said("sales_prime")).to eq([ "Today, 5 to 10 emails to people you know should go out from the sales inbox. None have gone out this week, and the most is 30." ])
    expect(said("sales_prime", to: superadmin).size).to eq(1)
    rep.update!(hand_sent: { "2026-12-21" => 6 })
    morning(2026, 12, 22)
    expect(said("sales_prime").last).to end_with("6 have gone out this week, and the most is 30.")
    rep.update!(hand_sent: { "2026-12-21" => 30 })
    morning(2026, 12, 23)
    morning(2026, 12, 25)
    expect(said("sales_prime").size).to eq(2)
    morning(2026, 12, 28)
    expect(said("sales_prime").size).to eq(3)
  end

  it "says what isn't set up" do
    allow(Sales::Settings).to receive(:host).and_return(nil)
    morning(2026, 12, 21)
    expect(said("sales_prime").sole).to end_with("The sales domain isn't set up in CocoScout yet.")
    morning(2027, 1, 4)
    expect(said("sales_week").sole).to eq("Sales emails can't go out yet. The sales domain isn't set up yet.")
  end

  it "reminds superadmins when there is no rep" do
    rep.destroy!
    morning(2026, 12, 21)
    expect(said("sales_prime", to: superadmin).sole).to end_with("Add a sales rep in Sales settings, so CocoScout can count them.")
  end

  it "says once each week what can go out, and nothing when no one is left to write to" do
    morning(2027, 1, 4)
    expect(said("sales_week").last).to start_with("No leads are in Sales yet.")
    lead = create(:lead, stage: "chosen", sales_program: program, sales_rep: rep)
    morning(2027, 1, 5)
    morning(2027, 1, 11)
    expect(said("sales_week").last).to eq("Up to 50 sales emails can go out this week. 1 lead is waiting for a first email, and no follow-ups are due.")
    # A holiday Monday: Tuesday instead.
    morning(2027, 1, 18)
    expect(said("sales_week").size).to eq(2)
    morning(2027, 1, 19)
    expect(said("sales_week").size).to eq(3)
    lead.update!(stage: "not_a_fit")
    morning(2027, 1, 25)
    expect(said("sales_week").size).to eq(3)
  end
end
