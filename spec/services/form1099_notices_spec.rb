# frozen_string_literal: true

require "rails_helper"

# What is left on last year's 1099s (Tax::YearEndSteps), where managers are
# told about it: Home's Actions box, the Taxes page's tile, and three
# notifications (Tim, 2026-12-28).
RSpec.describe Form1099Notices, type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner, time_zone: "Central Time (US & Canada)") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:thea) { create(:person, name: "Thea Fox", email: "thea@example.com", user: create(:user)) }
  let(:sam) { create(:person, name: "Sam Staffer", email: "sam@example.com", user: create(:user)) }
  let(:path) { "/manage/money/taxes/1099s?tax_year=2026" }

  def pay!(person, cents, at: Time.zone.local(2026, 6, 1))
    batch = create(:payout_batch, organization: org, kind: "staff_pay", status: "completed", payday: at.to_date)
    item = PayoutBatchItem.create!(payout_batch: batch, payee: person, amount_cents: cents, status: "pending")
    PayoutContribution.create!(payout_batch: batch, payout_batch_item: item, payee: person, category: "performer", amount_cents: cents, label: "Show pay")
    item.update!(status: "paid", paid_at: at)
    PayoutLedgerEntry.post!(organization: org, payee: person, entry_type: "payout", amount_cents: -cents, source: item, occurred_at: at, category: "performer")
  end

  def payer_details!
    org.create_tax_setting!(legal_name: "Stars & Garters LLC", ein: "123456789", address_line1: "1 Stage Door", city: "Chicago", state: "IL", zip: "60601", phone: "312-555-0100")
    org.reload
  end

  def w9_for(person, consent: true)
    create(:w9_submission, organization: org, person: person, legal_name: person.name, e_delivery_consented_at: (consent ? Time.zone.local(2026, 3, 4) : nil))
  end

  def create_all! = TaxForm1099.generate_for_year!(organization: org, tax_year: 2026).index_by(&:person_id)
  def steps(month = 1, day = 13, year: 2027) = Tax::YearEndSteps.new(org, today: Date.new(year, month, day))
  def sweep(month, day, year: 2027) = described_class.sweep(now: ActiveSupport::TimeZone["America/Chicago"].local(year, month, day, 9, 40))

  before do
    pay!(thea, 7_200_00)
    pay!(sam, 2_600_00)
  end

  describe Tax::YearEndSteps do
    it "goes through the steps in order, and has nothing once every 1099 is filed" do
      expect(steps).to have_attributes(next_step: :create, words: "2 people need a 2026 1099", total: 2,
                                       detail: "Add your payer details first, with a phone number. Each person's copy and the IRS filing are due February 1, 2027.")
      payer_details!
      expect(steps.detail).to eq("Each person's copy and the IRS filing are due February 1, 2027.")

      w9_for(thea)
      w9_for(sam, consent: false)
      forms = create_all!
      expect(steps).to have_attributes(words: "Two 1099s to review", still_to_do: "2 to review")

      forms.each_value(&:mark_ready!)
      expect(steps).to have_attributes(words: "One 1099 ready to send", still_to_do: "1 to send and 1 to print and mail")
      forms[thea.id].mark_delivered!
      expect(steps).to have_attributes(words: "One 1099 to print and mail", still_to_do: "1 to print and mail and 1 to file with the IRS")
      forms[sam.id].mark_delivered!
      expect(steps.words).to eq("Two 1099s to file with the IRS by February 1")
      expect(steps(2, 3)).to have_attributes(words: "Two 1099s still to file with the IRS", detail: "Each person's copy and the IRS filing were due February 1, 2027.")

      forms.each_value(&:mark_filed!)
      expect(steps).to have_attributes(any?: false, words: nil, total: 0)
    end

    it "says when a 1099 waits on a W-9 only once nothing else can be done" do
      payer_details!
      w9_for(thea)
      forms = create_all!
      expect(steps.words).to eq("One 1099 to review")
      forms[thea.id].mark_ready!
      forms[thea.id].mark_delivered!
      forms[thea.id].mark_filed!
      expect(steps.words).to eq("One 1099 waiting on a W-9")
    end

    it "stops counting people with no 1099 after February, and keeps one that was created until it is filed" do
      expect(steps(2, 28).any?).to be(true)
      expect(steps(3, 1).any?).to be(false)

      payer_details!
      w9_for(thea)
      TaxForm1099.generate_for_year!(organization: org, tax_year: 2026, person_id: thea.id)
      expect(steps(3, 1)).to have_attributes(words: "One 1099 to review", total: 1)
    end

    it "has nothing in the year the pay is for" do
      expect(steps(12, 31, year: 2026).any?).to be(false)
    end
  end

  describe "the notifications" do
    it "sends one to create them, one a week before, and one on the due day, never an email" do
      expect { sweep(12, 31, year: 2026) }.not_to change(Notification, :count)
      expect { sweep(1, 1) }.not_to change(Notification, :count)
      expect { sweep(1, 2) }.to change(Notification, :count).by(1).and(not_change { ActionMailer::Base.deliveries.size })
      expect(Notification.last).to have_attributes(user_id: owner.id, organization_id: org.id, kind: "forms_1099_to_create", category: "pay", path: path,
                                                   title: "2 people need a 2026 1099. Each one is due to the person and to the IRS by Monday, February 1")
      expect { sweep(1, 3) }.not_to change(Notification, :count)
      expect { sweep(1, 24) }.not_to change(Notification, :count)

      expect { sweep(1, 25) }.to change(Notification, :count).by(1)
      expect(Notification.last).to have_attributes(kind: "forms_1099_due_soon", title: "2026 1099s are due Monday, February 1. Still to do in CocoScout: 2 to create")
      expect { sweep(1, 26) }.not_to change(Notification, :count)

      expect { sweep(2, 1) }.to change(Notification, :count).by(1)
      expect(Notification.last).to have_attributes(kind: "forms_1099_due_today", title: "2026 1099s are due today. Still to do in CocoScout: 2 to create")
      expect { sweep(2, 1) }.not_to change(Notification, :count)
      expect { sweep(2, 2) }.not_to change(Notification, :count)
    end

    it "goes to the owner and every manager, and to nobody else on the team" do
      manager, bookkeeper = create(:user), create(:user)
      create(:organization_role, :manager, user: manager, organization: org)
      create(:organization_role, user: bookkeeper, organization: org, company_role: "viewer", module_grants: OrganizationAccess.grants_for_roles([ "bookkeeper" ]))
      sweep(1, 4)
      expect(Notification.pluck(:user_id)).to contain_exactly(owner.id, manager.id)
    end

    it "says nothing when nobody needs one, every one is filed, or the plan has no Money" do
      payer_details!
      [ thea, sam ].each { |person| w9_for(person) }
      create_all!.each_value { |form| form.mark_ready! && form.mark_delivered! && form.mark_filed! }
      [ [ 1, 4 ], [ 1, 25 ], [ 2, 1 ] ].each { |day| expect { sweep(*day) }.not_to change(Notification, :count) }

      TaxForm1099.delete_all
      allow_any_instance_of(Organization).to receive(:feature_available?).and_return(false)
      expect { sweep(1, 4) }.not_to change(Notification, :count)
    end

    it "takes back a notice nobody opened once what it says is done, and leaves an opened one" do
      sweep(1, 4)
      travel_to(Time.zone.local(2027, 1, 5, 12)) do
        payer_details!
        [ thea, sam ].each { |person| w9_for(person) }
        post handle_signin_path, params: { email_address: owner.email_address, password: password }
        post manage_create_money_tax_1099s_path, params: { tax_year: 2026 }
        expect(TaxForm1099.count).to eq(2)
        expect(Notification.count).to eq(0)
      end

      sweep(1, 25)
      Notification.last.mark_read!
      TaxForm1099.find_each { |form| form.mark_ready! && form.mark_delivered! && form.mark_filed! }
      described_class.retract(org, today: Date.new(2027, 1, 26))
      expect(Notification.sole.kind).to eq("forms_1099_due_soon")
    end
  end

  describe "Home and the Taxes page" do
    around { |example| travel_to(Time.zone.local(2027, 1, 13, 12)) { example.run } }

    def home_line
      get manage_path
      expect(response).to have_http_status(:ok)
      Nokogiri::HTML(response.body).at_css("[data-status='1099s']")
    end

    it "shows the next step on Home, leading to the 1099s, until every one is filed" do
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
      expect(home_line.text).to include("2 people need a 2026 1099", "due February 1, 2027")
      expect(home_line["href"]).to eq(path)

      payer_details!
      [ thea, sam ].each { |person| w9_for(person) }
      forms = create_all!
      expect(home_line.text).to include("Two 1099s to review")
      forms.each_value { |form| form.mark_ready! && form.mark_delivered! && form.mark_filed! }
      expect(home_line).to be_nil
    end

    it "keeps pay and tax forms off Home for someone who holds a role" do
      bookkeeper = create(:user, password: password)
      create(:organization_role, user: bookkeeper, organization: org, company_role: "viewer", module_grants: OrganizationAccess.grants_for_roles([ "bookkeeper" ]))
      post handle_signin_path, params: { email_address: bookkeeper.email_address, password: password }
      expect(home_line).to be_nil
    end

    it "counts everyone whose 1099 isn't finished on the Taxes page's tile" do
      payer_details!
      [ thea, sam ].each { |person| w9_for(person) }
      forms = create_all!
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
      tile = -> { get(manage_money_taxes_path) && Nokogiri::HTML(response.body).css("a[href='#{path}']").first.text.squish }
      expect(tile.call).to eq("2 1099s and W-9s")
      forms.each_value { |form| form.mark_ready! && form.mark_delivered! && form.mark_filed! }
      expect(tile.call).to eq("1099s and W-9s")
    end
  end
end
