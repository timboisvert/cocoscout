# frozen_string_literal: true

require "rails_helper"

# W-9s and 1099s for everyone an organization pays personally, not only its
# staff (Tim, 2026-11-22): a daily check requests a W-9 by email and
# notification at $1,500 paid in the year, reminds weekly until it's in, the
# person's page shows their year against the 1099 line, the Taxes page shows
# where each person stands, and their 1099 is generated with the staff's.
RSpec.describe "W-9s for performers and contract people", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:performer) { create(:user, password: password) }
  let!(:person) { create(:person, user: performer, name: "Thea Fox", email: performer.email_address).tap { |p| performer.update!(default_person: p) } }
  let(:year) { Time.current.year }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    PerformerTaxTemplates.ensure!
  end

  def sign_in(user)
    get signout_path
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def pay!(cents, at: Time.current.beginning_of_year + 2.months)
    batch = create(:payout_batch, organization: org, kind: "staff_pay", status: "completed", payday: at.to_date)
    item = PayoutBatchItem.create!(payout_batch: batch, payee: person, amount_cents: cents, status: "pending")
    PayoutContribution.create!(payout_batch: batch, payout_batch_item: item, payee: person, category: "performer",
                               amount_cents: cents, label: "Show pay")
    item.update!(status: "paid", paid_at: at)
    PayoutLedgerEntry.post!(organization: org, payee: person, entry_type: "payout", amount_cents: -cents,
                            source: item, occurred_at: at, category: "performer")
  end

  # Mid-year: the reminder below is 8 days on, and the sweep reads the year
  # it runs in, so in the last week of December that was next year (it
  # stopped a deploy on 2026-12-24).
  it "requests a W-9 at $1,500 by email and notification, then reminds weekly until it's in" do
    travel_to Time.current.change(month: 6, day: 15, hour: 12)
    pay!(1_400_00)
    expect { PerformerW9SweepJob.perform_now }.not_to(change(W9Request, :count))

    pay!(200_00)
    expect { PerformerW9SweepJob.perform_now }.to change(W9Request, :count).by(1)
      .and have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)
    request = W9Request.find_by!(organization: org, person: person)
    expect(performer.notifications.last.title).to include("Stars & Garters needs a W-9 from you")

    # Nothing again the next day; a reminder a week on.
    expect { PerformerW9SweepJob.perform_now(now: 1.day.from_now) }.not_to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)
    expect { PerformerW9SweepJob.perform_now(now: 8.days.from_now) }.to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)
    expect(request.reload.last_reminded_at).to be_present
  end

  # Tim, 2026-12-24: the sweep stopped on January 1, the month the year's
  # W-9s are needed (1099s are due on the 31st).
  describe "in January, for the year just ended" do
    before { travel_to Time.zone.local(2027, 1, 10, 12) }

    it "keeps requesting and reminding someone who reached the 1099 amount, and shows them that year" do
      pay!(2_300_00, at: Time.zone.local(2026, 3, 1, 12))
      expect { PerformerW9SweepJob.perform_now }.to change(W9Request, :count).by(1)
        .and have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)
      expect { PerformerW9SweepJob.perform_now(now: 1.day.from_now) }.not_to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)
      expect { PerformerW9SweepJob.perform_now(now: 8.days.from_now) }.to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)

      sign_in(performer)
      get my_tax_year_path(org.id)
      expect(response.body).to include("Your 2026 with Stars &amp; Garters", "$2,300", "You were paid more than $2,000 in 2026", "by February 1, 2027")
    end

    it "leaves alone someone who ended the year under the 1099 amount" do
      pay!(1_700_00, at: Time.zone.local(2026, 3, 1, 12))
      expect { PerformerW9SweepJob.perform_now }.not_to(change(W9Request, :count))
    end

    it "stops for last year once January is over" do
      pay!(2_300_00, at: Time.zone.local(2026, 3, 1, 12))
      expect { PerformerW9SweepJob.perform_now(now: Time.zone.local(2027, 2, 1, 12)) }.not_to(change(W9Request, :count))
    end

    it "requests once from someone due in both years" do
      pay!(2_300_00, at: Time.zone.local(2026, 3, 1, 12))
      pay!(1_600_00, at: Time.zone.local(2027, 1, 5, 12))
      expect { PerformerW9SweepJob.perform_now }.to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request).once
      sign_in(performer)
      get my_tax_year_path(org.id)
      expect(response.body).to include("Your 2027 with Stars &amp; Garters")
    end
  end

  it "shows them their year, takes their W-9, and stops the reminders" do
    pay!(1_640_00)
    PerformerW9SweepJob.perform_now
    sign_in(performer)

    get my_tax_year_path(org.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("$1,640", "W-9 requested", "1099-NEC", "$2,000", "Fill in your W-9",
                                     "https://www.irs.gov/forms-pubs/about-form-w-9", "What a 1099-NEC is")

    get my_w9_path(org.id)
    expect(response).to have_http_status(:ok)
    post my_w9_path(org.id), params: {
      certify: "1",
      w9: { legal_name: "Thea Fox", tax_classification: "individual", address_line1: "1 Main St", city: "Chicago",
            state: "IL", zip: "60601", tin_type: "ssn", tin: "123456789", signature_name: "Thea Fox" }
    }
    expect(response).to redirect_to(my_tax_year_path(org.id))
    expect(org.w9_submissions.current.find_by(person: person)).to be_present
    expect { PerformerW9SweepJob.perform_now(now: 8.days.from_now) }.not_to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)
  end

  it "includes a contractor paid by hand: requested, shown their year, and pointed to it from My Contracts and My Payments" do
    # Mid-year, like the first example: the payment is dated in March, which
    # the sweep can't see from January (it stopped a deploy on 2027-01-01).
    travel_to Time.current.change(month: 6, day: 15, hour: 12)
    contractor = create(:contractor, organization: org, name: "Thea Fox Productions", email: performer.email_address, person: person)
    contract = create(:contract, :active, organization: org, contractor: contractor, contractor_name: "Thea Fox Productions")
    contract.contract_payments.create!(description: "Mar 6 show", amount: 1_600, direction: "outgoing", due_date: Date.current.beginning_of_year + 2.months)
            .pay_offline!(method: "check", paid_on: Date.current.beginning_of_year + 2.months)

    expect { PerformerW9SweepJob.perform_now }.to change(W9Request, :count).by(1)
    sign_in(performer)
    get my_tax_year_path(org.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("$1,600")

    get my_contracts_path
    expect(response.body).to include("data-my-tax-years", "Stars &amp; Garters", "$1,600 paid to you in #{year}", "W-9 requested", my_tax_year_path(org.id))
    get my_payments_path
    expect(response.body).to include("data-my-tax-years", "Taxes with the organizations that pay you")
  end

  it "turns away someone the organization has never paid" do
    sign_in(performer)
    get my_tax_year_path(org.id)
    expect(response).to redirect_to(my_dashboard_path)
  end

  it "shows the manager who's been paid and requested, and generates their 1099 with the staff's" do
    # Mid-year, like the first example: the payment is dated in March, which
    # the sweep can't see from January (it stopped a deploy on 2027-01-01).
    travel_to Time.current.change(month: 6, day: 15, hour: 12)
    pay!(2_100_00)
    PerformerW9SweepJob.perform_now
    sign_in(owner)

    # Everyone paid is on one list in Money → Taxes (Tim, 2026-11-28).
    get manage_money_tax_1099s_path(tax_year: year)
    expect(response.body).to include("Needs a 1099", "Thea Fox", "Performer", "$2,100.00", "W-9 requested #{Time.current.strftime('%b %-d')}")

    org.create_tax_setting!(legal_name: "Stars & Garters LLC", ein: "123456789", address_line1: "1 State St",
                            city: "Chicago", state: "IL", zip: "60601", phone: "312-555-0100")
    forms = TaxForm1099.generate_for_year!(organization: org, tax_year: year)
    expect(forms.map(&:person_id)).to eq([ person.id ])
    expect(forms.first.nec_box1_cents).to eq(2_100_00)
  end
end
