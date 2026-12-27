# frozen_string_literal: true

require "rails_helper"

# Money → Taxes → 1099s and W-9s (Tim, 2026-11-28): everyone the organization
# paid in a year on one list, sorted by who needs a 1099, each with a page of
# their own; the 1099s are created, reviewed, sent, and filed from here.
RSpec.describe "Manage::Tax1099s", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:year) { 2026 }
  let(:december) { Time.zone.local(2026, 12, 5, 12) }
  let(:january) { Time.zone.local(2027, 1, 13, 12) }

  # On staff and a performer: over the line only with both kinds of pay.
  let(:sam) { create(:person, name: "Sam Staffer", email: "sam@example.com", user: create(:user)) }
  let!(:member) { create(:organization_staff_member, organization: org, person: sam, acknowledged_at: 1.year.ago) }
  # A performer well over the line, with an account and no W-9.
  let(:thea) { create(:person, name: "Thea Fox", email: "thea@example.com", user: create(:user)) }
  # Close to the line, and far under it with no account.
  let(:noor) { create(:person, name: "Noor Near", email: "noor@example.com", user: create(:user)) }
  let(:sid) { create(:person, name: "Sid Small", email: "sid@example.com", user: nil) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def pay!(person, cents, category: "performer", at: Time.zone.local(2026, 6, 1), label: "Show pay")
    batch = create(:payout_batch, organization: org, kind: "staff_pay", status: "completed", payday: at.to_date)
    item = PayoutBatchItem.create!(payout_batch: batch, payee: person, amount_cents: cents, status: "pending")
    PayoutContribution.create!(payout_batch: batch, payout_batch_item: item, payee: person, category: category, amount_cents: cents, label: label)
    item.update!(status: "paid", paid_at: at)
    PayoutLedgerEntry.post!(organization: org, payee: person, entry_type: "payout", amount_cents: -cents, source: item, occurred_at: at, category: category)
  end

  def payer_details!
    org.create_tax_setting!(legal_name: "Stars & Garters LLC", ein: "123456789", address_line1: "1 Stage Door", city: "Chicago", state: "IL", zip: "60601", phone: "312-555-0100")
  end

  def w9_for(person, consent: true, **attrs)
    create(:w9_submission, organization: org, person: person, legal_name: person.name,
                           e_delivery_consented_at: (consent ? Time.zone.local(2026, 3, 4) : nil), **attrs)
  end

  before do
    PerformerTaxTemplates.ensure!
    pay!(sam, 1_400_00, category: "staffing", label: "Worked hours (56h)", at: Time.zone.local(2026, 5, 1))
    pay!(sam, 1_200_00, at: Time.zone.local(2026, 9, 1))
    pay!(thea, 7_200_00)
    pay!(noor, 1_200_00)
    pay!(sid, 150_00)
    sign_in(owner)
  end

  it "keeps viewers out" do
    viewer = create(:user, password: password)
    create(:organization_role, user: viewer, organization: org, company_role: "viewer")
    sign_in(viewer)

    get manage_money_tax_1099s_path
    expect(response).to redirect_to(manage_path)
  end

  describe "while the year is running" do
    around { |example| travel_to(december) { example.run } }

    it "sorts everyone paid by whether they need a 1099, with the kinds of pay on each row" do
      get manage_money_tax_1099s_path
      expect(response).to have_http_status(:ok)
      body = Nokogiri::HTML(response.body)

      needs = body.at_css("[data-tax-group='needs']")
      expect(needs.text).to include("Needs a 1099", "Thea Fox", "Sam Staffer", "Staff pay $1,400.00 · Show pay $1,200.00", "$2,600.00")
      expect(needs.text).not_to include("Noor Near")
      # Missing W-9s come first: Thea (no W-9, larger) before Sam.
      expect(needs.text.index("Thea Fox")).to be < needs.text.index("Sam Staffer")
      # Each row opens the person's page, and wraps on a phone.
      row = needs.at_css("a[data-tax-row='needs']")
      expect(row["href"]).to eq(manage_money_tax_1099s_person_path(thea.id, tax_year: 2026))
      expect(row["class"]).to include("flex-wrap sm:flex-nowrap")

      expect(body.at_css("[data-tax-group='close']").text).to include("Close to $2,000", "Noor Near")
      expect(body.at_css("[data-tax-group='none']").text).to include("1 person paid less than $1,000", "Sid Small")

      # The To do list is about W-9s until the year is over; nothing is created yet.
      todo = body.at_css("[data-tax-todo]").text
      expect(todo).to include("To do", "W-9s from the 2 people who need a 1099", "0 of 2 are on file", "From January 1, 2027", "February 1, 2027")
      expect(response.body).to include("Send a reminder now")
      expect(response.body).not_to include("Create the 1099s?")
      expect(body.at_css("[data-tax-tiles]").text).to include("Need a 1099 so far", "Missing a W-9", "Close to $2,000", "No 1099 needed")
    end

    it "narrows the lists to one kind of pay, the amounts still everything each person was paid" do
      get manage_money_tax_1099s_path(tax_year: 2026, paid_as: "staff")
      body = Nokogiri::HTML(response.body)
      needs = body.at_css("[data-tax-group='needs']").text
      expect(needs).to include("Sam Staffer", "$2,600.00")
      expect(needs).not_to include("Thea Fox")
      expect(body.at_css("[data-tax-group='close']")).to be_nil

      # An unknown kind is no filter at all.
      get manage_money_tax_1099s_path(tax_year: 2026, paid_as: "everyone'; drop")
      expect(Nokogiri::HTML(response.body).at_css("[data-tax-group='needs']").text).to include("Thea Fox", "Sam Staffer")
    end

    it "requests the missing W-9s from the people who need a 1099, each the way they are requested" do
      expect {
        post manage_remind_w9s_money_tax_1099s_path, params: { tax_year: 2026 }
      }.to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request).and have_enqueued_mail(StaffTaxFormMailer, :w9_request)

      expect(response).to redirect_to(manage_money_tax_1099s_path(tax_year: 2026))
      expect(flash[:notice]).to include("Requested a W-9 from Thea Fox and Sam Staffer.")
      expect(W9Request.find_by(organization: org, person: thea)).to be_present
      expect(member.reload.w9_requested_at).to be_present
      # Noor is only close, so nobody chases Noor from here.
      expect(W9Request.find_by(organization: org, person: noor)).to be_nil
    end

    it "says who can't be requested through CocoScout instead of offering a button that fails" do
      pay!(sid, 2_000_00)
      get manage_money_tax_1099s_path
      expect(response.body).to include("No CocoScout account to request a W-9 through")

      get manage_money_tax_1099s_person_path(sid.id, tax_year: 2026)
      expect(response.body).to include("Sid Small has no CocoScout account to request a W-9 through")
      expect(response.body).not_to include("Request a W-9 from Sid Small?")

      expect {
        post manage_request_w9_money_tax_1099s_person_path(sid.id), params: { tax_year: 2026 }
      }.not_to have_enqueued_mail(StaffTaxFormMailer, :performer_w9_request)
      expect(flash[:alert]).to include("no CocoScout account")
    end

    it "shows one person's year: the amount, how it is made, every payment, the W-9, and the 1099's place" do
      w9_for(sam)
      get manage_money_tax_1099s_person_path(sam.id, tax_year: 2026)
      expect(response).to have_http_status(:ok)
      body = Nokogiri::HTML(response.body)

      expect(body.at_css("[data-tax-amount]").text).to include("Paid in 2026 so far", "$2,600.00",
                                                             "Sam Staffer is over $2,000 only with staff pay and show pay counted together")
      payments = body.at_css("[data-tax-payments]").text
      expect(payments).to include("Sep 1", "Show pay", "May 1", "Staff pay", "Worked hours (56h)", "Payout run", "$1,400.00")
      expect(body.at_css("[data-tax-w9]").text).to include("On file", "Individual/sole proprietor", "Agreed to get it electronically")
      expect(body.at_css("[data-tax-form]").text).to include("created from January 1, 2027")
      expect(response.body).to include(manage_w9_money_tax_1099s_person_path(sam.id, tax_year: 2026))
    end

    it "serves the signed W-9 as a PDF and logs who opened it" do
      w9_for(thea)
      expect {
        get manage_w9_money_tax_1099s_person_path(thea.id, tax_year: 2026)
      }.to change(TaxDocumentAccess, :count).by(1)
      expect(response.media_type).to eq("application/pdf")
      expect(TaxDocumentAccess.last.user).to eq(owner)
    end

    it "has no page for someone the organization didn't pay that year, or for another organization's people" do
      stranger = create(:person, name: "Nobody Paid")
      get manage_money_tax_1099s_person_path(stranger.id, tax_year: 2026)
      expect(response).to have_http_status(:not_found)

      # Paid in 2026, so no page for 2025.
      get manage_money_tax_1099s_person_path(thea.id, tax_year: 2025)
      expect(response).to have_http_status(:not_found)

      # Someone only another organization paid, W-9 and all.
      other = create(:organization, :pro)
      elsewhere = create(:person, name: "Elsa Elsewhere")
      create(:w9_submission, organization: other, person: elsewhere)
      get manage_money_tax_1099s_person_path(elsewhere.id, tax_year: 2026)
      expect(response).to have_http_status(:not_found)
      expect { get manage_w9_money_tax_1099s_person_path(elsewhere.id, tax_year: 2026) }.not_to change(TaxDocumentAccess, :count)
      expect(response).to have_http_status(:not_found)
    end

    it "doesn't create 1099s before the year is over" do
      payer_details!
      expect {
        post manage_create_money_tax_1099s_path, params: { tax_year: 2026 }
      }.not_to(change { org.tax_form_1099s.count })
      expect(flash[:alert]).to include("can be created from January 1, 2027")
    end
  end

  describe "once the year is over" do
    around { |example| travel_to(january) { example.run } }
    before { payer_details! }

    let!(:sam_w9) { w9_for(sam) }

    def create_forms!
      post manage_create_money_tax_1099s_path, params: { tax_year: 2026 }
    end

    it "creates a 1099 only for the people at or over the line, never for everyone paid" do
      get manage_money_tax_1099s_path(tax_year: 2026)
      expect(response.body).to include("Create the 1099s", "2 people need a 1099 that hasn't been created yet")

      expect { create_forms! }.to change { org.tax_form_1099s.count }.by(2)
      expect(response).to redirect_to(manage_money_tax_1099s_path(tax_year: 2026))
      expect(org.tax_form_1099s.pluck(:person_id)).to contain_exactly(sam.id, thea.id)
      expect(org.tax_form_1099s.find_by(person: sam)).to have_attributes(status: "draft", nec_box1_cents: 2_600_00, recipient_e_delivery_consented: true)

      get manage_money_tax_1099s_path(tax_year: 2026)
      body = Nokogiri::HTML(response.body)
      expect(body.at_css("[data-tax-tiles]").text).to include("To review", "Waiting on a W-9", "Reviewed, ready to go out", "Sent")
      expect(body.at_css("[data-tax-todo]").text).to include("Review the 1099s: 0 of 1 done", "Thea Fox can't be reviewed until the W-9 is in")
      expect(response.body).to include("Review Sam Staffer")
    end

    it "refuses to create without payer details" do
      org.tax_setting.update!(ein: nil, ein_last4: nil)
      create_forms!
      expect(response).to redirect_to(manage_staffing_settings_section_path(section: "taxes"))
      expect(flash[:alert]).to match(/payer details/i)
    end

    it "creates one below the line only when a manager chooses to, and only that person's" do
      get manage_money_tax_1099s_person_path(sid.id, tax_year: 2026)
      expect(response.body).to include("Create a 1099 anyway")

      post manage_create_money_tax_1099s_person_path(sid.id), params: { tax_year: 2026 }
      expect(org.tax_form_1099s.count).to eq(0)
      expect(flash[:alert]).to include("doesn't need a 2026 1099")

      expect {
        post manage_create_money_tax_1099s_person_path(sid.id), params: { tax_year: 2026, anyway: "1" }
      }.to change { org.tax_form_1099s.count }.by(1)
      expect(org.tax_form_1099s.pluck(:person_id)).to eq([ sid.id ])
    end

    it "leaves a corporation out, with its own line on the list" do
      w9_for(thea, tax_classification: "c_corporation")
      create_forms!
      expect(org.tax_form_1099s.pluck(:person_id)).to eq([ sam.id ])

      get manage_money_tax_1099s_path(tax_year: 2026)
      expect(Nokogiri::HTML(response.body).at_css("[data-tax-group='none']").text).to include("1 corporation paid $2,000 or more", "Thea Fox")
    end

    it "reviews, sends, and files a 1099 for someone who agreed to get it electronically" do
      create_forms!
      form = org.tax_form_1099s.find_by!(person: sam)

      # Not before it's reviewed.
      expect { post manage_deliver_money_tax_1099_path(form) }.not_to have_enqueued_mail(StaffTaxFormMailer, :form_1099_ready)
      expect(flash[:alert]).to include("isn't reviewed yet")

      post manage_review_money_tax_1099_path(form)
      expect(form.reload.status).to eq("ready")
      expect(response).to redirect_to(manage_money_tax_1099s_path(tax_year: 2026))

      get manage_money_tax_1099s_person_path(sam.id, tax_year: 2026)
      expect(response.body).to include("Send it to Sam Staffer", "Reviewed, ready to send")

      expect { post manage_deliver_money_tax_1099_path(form) }.to have_enqueued_mail(StaffTaxFormMailer, :form_1099_ready)
      expect(form.reload).to have_attributes(status: "delivered", stage: :sent)

      post manage_mark_filed_money_tax_1099_path(form), params: { filing_reference: "A-42", filing_notes: "Filed" }
      expect(form.reload).to have_attributes(status: "filed", filing_reference: "A-42")
      expect(form.filed_at).to be_present
    end

    it "never emails a 1099 to someone who didn't agree to get it electronically: it is printed and marked as mailed" do
      w9_for(thea, consent: false)
      create_forms!
      form = org.tax_form_1099s.find_by!(person: thea)
      expect(form.recipient_e_delivery_consented).to be(false)
      post manage_review_money_tax_1099_path(form)

      expect { post manage_deliver_money_tax_1099_path(form) }.not_to have_enqueued_mail(StaffTaxFormMailer, :form_1099_ready)
      expect(flash[:alert]).to include("didn't agree to get the 1099 electronically")
      expect(form.reload.status).to eq("ready")

      get manage_money_tax_1099s_person_path(thea.id, tax_year: 2026)
      expect(response.body).to include("Print the copy to mail", "Mark as mailed", manage_recipient_copy_money_tax_1099_path(form))
      expect(response.body).not_to include("Send it to Thea Fox")

      get manage_recipient_copy_money_tax_1099_path(form)
      expect(response.media_type).to eq("application/pdf")
      expect(response.headers["Content-Disposition"]).to include("Copy B")

      expect { post manage_mark_mailed_money_tax_1099_path(form) }.not_to have_enqueued_mail(StaffTaxFormMailer, :form_1099_ready)
      expect(form.reload).to have_attributes(status: "delivered", stage: :mailed)
    end

    it "sends every reviewed 1099 at once, leaving the paper ones, and marks all that went out as filed" do
      w9_for(thea, consent: false)
      create_forms!
      org.tax_form_1099s.each(&:mark_ready!)

      get manage_money_tax_1099s_path(tax_year: 2026)
      expect(response.body).to include("Send the 1 that is ready", "Thea Fox didn't agree to get the 1099 electronically")

      expect {
        post manage_deliver_ready_money_tax_1099s_path, params: { tax_year: 2026 }
      }.to have_enqueued_mail(StaffTaxFormMailer, :form_1099_ready).once
      expect(org.tax_form_1099s.find_by(person: sam).status).to eq("delivered")
      expect(org.tax_form_1099s.find_by(person: thea).status).to eq("ready")

      post manage_mark_all_filed_money_tax_1099s_path(tax_year: 2026), params: { filing_reference: "Batch 7" }
      expect(org.tax_form_1099s.find_by(person: sam)).to have_attributes(status: "filed", filing_reference: "Batch 7")
      expect(org.tax_form_1099s.find_by(person: thea).status).to eq("ready")
    end

    it "edits the adjustment, which sends a reviewed 1099 back to review, and won't edit one that has gone out" do
      create_forms!
      form = org.tax_form_1099s.find_by!(person: sam)
      form.mark_ready!

      patch manage_update_money_tax_1099_path(form), params: { adjustment_dollars: "500", adjustment_note: "Cash bonus", federal_withheld_dollars: "0" }
      expect(form.reload).to have_attributes(adjustment_cents: 500_00, adjustment_note: "Cash bonus", status: "draft")
      expect(response).to redirect_to(manage_money_tax_1099s_person_path(sam.id, tax_year: 2026))

      form.update!(status: "delivered", delivered_at: Time.current)
      patch manage_update_money_tax_1099_path(form), params: { adjustment_dollars: "100" }
      expect(flash[:alert]).to match(/correction/i)
      expect(form.reload.adjustment_cents).to eq(500_00)
    end

    it "corrects a 1099 that has gone out with a new draft, and voids a draft" do
      create_forms!
      original = org.tax_form_1099s.find_by!(person: sam)
      original.update!(status: "delivered", delivered_at: Time.current)

      expect { post manage_correct_money_tax_1099_path(original) }.to change { org.tax_form_1099s.count }.by(1)
      expect(original.reload.status).to eq("corrected")
      correction = org.tax_form_1099s.find_by!(corrects_id: original.id)
      expect(correction.status).to eq("draft")

      delete manage_void_money_tax_1099_path(correction)
      expect(correction.reload.status).to eq("void")
      # One that has gone out can't be voided.
      original.update!(status: "delivered")
      delete manage_void_money_tax_1099_path(original)
      expect(original.reload.status).to eq("delivered")
    end

    it "hands over one file for the IRS with the payer's whole EIN" do
      get manage_irs_file_money_tax_1099s_path(format: :csv, tax_year: 2026)
      expect(response).to redirect_to(manage_money_tax_1099s_path(tax_year: 2026))

      create_forms!
      org.tax_form_1099s.find_by!(person: sam).mark_ready!
      get manage_irs_file_money_tax_1099s_path(format: :csv, tax_year: 2026)
      expect(response.media_type).to eq("text/csv")
      row = CSV.parse(response.body, headers: true).first
      expect(row.to_h).to include("Payer EIN" => "123456789", "Payer phone" => "312-555-0100", "Recipient name" => "Sam Staffer", "Recipient tax ID" => sam_w9.tin,
                                  "Box 1a: Nonemployee compensation" => "2600.00", "Box 1b: Cash tips (included in 1a)" => "0.00")
      # Thea's has no W-9, so it isn't reviewed and isn't in the file.
      expect(response.body).not_to include("Thea Fox")
    end

    # The 2026 form: tips in a box of their own, with what they were earned in.
    it "holds a 1099 with tips until the occupation is chosen, then files both, still inside the whole amount" do
      pay!(sam, 340_00, category: "staffing", label: "Tips", at: Time.zone.local(2026, 10, 1))
      create_forms!
      form = org.tax_form_1099s.find_by!(person: sam)
      expect(form).to have_attributes(nec_box1_cents: 2_940_00, tips_cents: 340_00, needs_tip_occupation?: true)

      get manage_money_tax_1099s_person_path(sam.id, tax_year: 2026)
      expect(response.body).to include("Tips, included in the staff pay above", "Choose the occupation", "101, Bartender")
      expect(response.body).not_to include("Mark as reviewed")
      post manage_review_money_tax_1099_path(form)
      expect(form.reload.status).to eq("draft")
      expect(flash[:alert]).to include("Choose what Sam Staffer was tipped for")

      patch manage_update_money_tax_1099_path(form), params: { adjustment_dollars: "0", federal_withheld_dollars: "0", tip_occupation_codes: [ "101", "999", "101" ] }
      expect(form.reload.tip_occupation_codes).to eq([ "101" ])
      get manage_money_tax_1099s_person_path(sam.id, tax_year: 2026)
      expect(response.body).to include("Tipped as: Bartender (101)", "Mark as reviewed")
      post manage_review_money_tax_1099_path(form)
      expect(form.reload.status).to eq("ready")

      get manage_irs_file_money_tax_1099s_path(format: :csv, tax_year: 2026)
      row = CSV.parse(response.body, headers: true).first
      expect(row.to_h).to include("Box 1a: Nonemployee compensation" => "2940.00", "Box 1b: Cash tips (included in 1a)" => "340.00", "Box 1c: Tipped occupation codes (TTOC)" => "101")

      # A changed occupation, or tax withheld, is reviewed again.
      patch manage_update_money_tax_1099_path(form), params: { adjustment_dollars: "0", federal_withheld_dollars: "0", tip_occupation_codes: %w[101 210] }
      expect(form.reload).to have_attributes(status: "draft", tip_occupation_codes: %w[101 210])
    end

    it "won't create a 1099 without a phone number for people to call about it" do
      org.tax_setting.update!(phone: nil)
      get manage_money_tax_1099s_path(tax_year: 2026)
      expect(response.body).to include("needs a phone number people can call")
      expect { create_forms! }.not_to(change { org.tax_form_1099s.count })
      expect(response).to redirect_to(manage_staffing_settings_section_path(section: "taxes"))
    end

    it "says when a draft is behind the payments, and brings it up to date" do
      create_forms!
      pay!(sam, 300_00, at: Time.zone.local(2026, 12, 30))

      get manage_money_tax_1099s_person_path(sam.id, tax_year: 2026)
      expect(response.body).to include("Bring the 1099 up to date", "the payments now add up to $2,900.00")

      post manage_create_money_tax_1099s_person_path(sam.id), params: { tax_year: 2026 }
      expect(org.tax_form_1099s.find_by!(person: sam).nec_box1_cents).to eq(2_900_00)
      expect(org.tax_form_1099s.count).to eq(2)
    end

    it "won't show or change another organization's 1099" do
      foreign = create(:tax_form_1099, organization: create(:organization, :pro), person: sam, tax_year: 2026, status: "ready")
      get manage_money_tax_1099_path(foreign)
      expect(response).to have_http_status(:not_found)
      get manage_recipient_copy_money_tax_1099_path(foreign)
      expect(response).to have_http_status(:not_found)
      post manage_deliver_money_tax_1099_path(foreign)
      expect(response).to have_http_status(:not_found)
      delete manage_void_money_tax_1099_path(foreign)
      expect(response).to have_http_status(:not_found)
      expect(foreign.reload.status).to eq("ready")
    end
  end

  it "sends the 1099s' old addresses under Staffing to their new ones" do
    get "/manage/staffing/taxes/1099s.csv?tax_year=2026"
    expect(response).to redirect_to("/manage/money/taxes/1099s/irs-file.csv?tax_year=2026")
    get "/manage/staffing/taxes/1099s/12"
    expect(response).to redirect_to("/manage/money/taxes/1099s/forms/12")
  end
end
