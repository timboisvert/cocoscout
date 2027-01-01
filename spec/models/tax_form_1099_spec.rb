# frozen_string_literal: true

require "rails_helper"

RSpec.describe TaxForm1099, type: :model do
  let(:org) { create(:organization, :pro) }
  let(:person) { create(:person, name: "Sam Staffer") }
  let!(:member) { create(:organization_staff_member, organization: org, person: person, first_name: "Sam", last_name: "Staffer") }
  let!(:w9) { create(:w9_submission, organization: org, person: person, organization_staff_member: member) }
  let!(:tax_setting) do
    org.create_tax_setting!(legal_name: "Stars & Garters LLC", ein: "123456789",
                            address_line1: "1 Stage Door", city: "Chicago", state: "IL", zip: "60601", phone: "312-555-0100")
  end

  describe ".generate_for_year!" do
    it "creates a draft per person paid in the year, snapshotting W-9 + payer details" do
      allow(Tax::YearEarnings).to receive(:for).and_return(
        person.id => Tax::YearEarnings::Result.new(person_id: person.id, paid_cents: 5_000_00,
                                                    reimbursement_cents: 0, onchain_cents: 5_000_00,
                                                    offline_cents: 0, onchain_return_cents: 0)
      )
      forms = described_class.generate_for_year!(organization: org, tax_year: 2026)
      expect(forms.size).to eq(1)
      form = forms.first
      expect(form.status).to eq("draft")
      expect(form.nec_box1_cents).to eq(5_000_00)
      expect(form.recipient_name).to eq(w9.legal_name)
      expect(form.recipient_tin_last4).to eq("6789")
      expect(form.payer_name).to eq("Stars & Garters LLC")
      expect(form.payer_ein_last4).to eq("6789")
    end

    it "refreshes editable drafts and leaves delivered forms frozen" do
      first_call = { person.id => Tax::YearEarnings::Result.new(person_id: person.id, paid_cents: 5_000_00,
                                                                 reimbursement_cents: 0, onchain_cents: 5_000_00,
                                                                 offline_cents: 0, onchain_return_cents: 0) }
      allow(Tax::YearEarnings).to receive(:for).and_return(first_call)
      described_class.generate_for_year!(organization: org, tax_year: 2026).first

      # Amount doubled the next time we look; a still-draft form updates.
      allow(Tax::YearEarnings).to receive(:for).and_return(
        person.id => Tax::YearEarnings::Result.new(person_id: person.id, paid_cents: 6_000_00,
                                                    reimbursement_cents: 0, onchain_cents: 6_000_00,
                                                    offline_cents: 0, onchain_return_cents: 0)
      )
      described_class.generate_for_year!(organization: org, tax_year: 2026)
      form = TaxForm1099.find_by!(organization: org, person: person, tax_year: 2026, corrects_id: nil)
      expect(form.nec_box1_cents).to eq(6_000_00)

      form.mark_delivered!
      allow(Tax::YearEarnings).to receive(:for).and_return(
        person.id => Tax::YearEarnings::Result.new(person_id: person.id, paid_cents: 7_000_00,
                                                    reimbursement_cents: 0, onchain_cents: 7_000_00,
                                                    offline_cents: 0, onchain_return_cents: 0)
      )
      described_class.generate_for_year!(organization: org, tax_year: 2026)
      expect(form.reload.nec_box1_cents).to eq(6_000_00)
    end

    it "generates a placeholder draft for someone without a W-9, marked undeliverable" do
      no_w9 = create(:person, name: "Blank Slate")
      create(:organization_staff_member, organization: org, person: no_w9, first_name: "Blank", last_name: "Slate")
      allow(Tax::YearEarnings).to receive(:for).and_return(
        no_w9.id => Tax::YearEarnings::Result.new(person_id: no_w9.id, paid_cents: 3_000_00,
                                                   reimbursement_cents: 0, onchain_cents: 3_000_00,
                                                   offline_cents: 0, onchain_return_cents: 0)
      )
      forms = described_class.generate_for_year!(organization: org, tax_year: 2026)
      expect(forms.size).to eq(1)
      expect(forms.first.recipient_tin_last4).to eq("0000")
      expect(forms.first.deliverable?).to be(false)
    end

    # Tim, 2026-11-28: creating used to draft a 1099 for everyone paid
    # anything. Only the people at or over the year's line get one now.
    def earned(cents_by_person)
      allow(Tax::YearEarnings).to receive(:for).and_return(cents_by_person.to_h do |id, cents|
        [ id, Tax::YearEarnings::Result.new(person_id: id, paid_cents: cents, reimbursement_cents: 0, onchain_cents: cents,
                                            offline_cents: 0, onchain_return_cents: 0) ]
      end)
    end

    it "drafts nothing for someone under the year's line, unless a manager creates theirs anyway" do
      earned(person.id => 1_999_99)
      expect(described_class.generate_for_year!(organization: org, tax_year: 2026)).to be_empty
      expect(org.tax_form_1099s.count).to eq(0)

      forms = described_class.generate_for_year!(organization: org, tax_year: 2026, person_id: person.id, anyway: true)
      expect(forms.map(&:nec_box1_cents)).to eq([ 1_999_99 ])
      # Below the line by choice, so the line doesn't hold it back.
      expect(forms.first.deliverable?).to be(true)
    end

    it "drafts nothing for a corporation, and creates one person's without anyone else's" do
      w9.update!(tax_classification: "llc", llc_tax_class: "S")
      other = create(:person, name: "Olive Other")
      earned(person.id => 5_000_00, other.id => 6_000_00)

      forms = described_class.generate_for_year!(organization: org, tax_year: 2026, person_id: person.id)
      expect(forms).to be_empty

      forms = described_class.generate_for_year!(organization: org, tax_year: 2026, person_id: other.id)
      expect(forms.map(&:person_id)).to eq([ other.id ])
      expect(org.tax_form_1099s.pluck(:person_id)).to eq([ other.id ])
    end

    it "creates a new draft after one was voided, and sends a reviewed one back to review when its amount changes" do
      earned(person.id => 5_000_00)
      described_class.generate_for_year!(organization: org, tax_year: 2026).first.void!
      form = described_class.generate_for_year!(organization: org, tax_year: 2026).first
      expect(form.status).to eq("draft")
      expect(org.tax_form_1099s.where(status: "void").count).to eq(1)

      form.mark_ready!
      earned(person.id => 5_500_00)
      described_class.generate_for_year!(organization: org, tax_year: 2026)
      expect(form.reload).to have_attributes(status: "draft", nec_box1_cents: 5_500_00)
    end

    it "refuses to run when payer details are incomplete" do
      tax_setting.update!(ein: nil, ein_last4: nil)
      expect {
        described_class.generate_for_year!(organization: org, tax_year: 2026)
      }.to raise_error(ArgumentError, /payer details/)
    end
  end

  describe "reported box 1 and threshold" do
    it "includes the manager's adjustment" do
      form = create(:tax_form_1099, organization: org, person: person, nec_box1_cents: 500_00, adjustment_cents: 100_00)
      expect(form.reported_box1_cents).to eq(600_00)
    end

    it "reflects the year's threshold" do
      form_2025 = build(:tax_form_1099, tax_year: 2025, nec_box1_cents: 500_00)
      form_2026 = build(:tax_form_1099, tax_year: 2026, nec_box1_cents: 500_00)
      expect(form_2025.under_threshold?).to be(true)  # $500 < $600 for 2025
      expect(form_2026.under_threshold?).to be(true) # 2026 threshold is $2,000
    end
  end

  it "renders a PDF that includes the reported amount and hides the full TIN on Copy B" do
    form = create(:tax_form_1099, organization: org, person: person, w9_submission: w9, nec_box1_cents: 4_200_00, tax_year: 2026)
    renderer_b = Tax::Form1099NecPdf.new(form, copy: :recipient)
    renderer_c = Tax::Form1099NecPdf.new(form, copy: :payer)
    expect(renderer_b.render).to start_with("%PDF")
    expect(renderer_c.render).to start_with("%PDF")
    expect(renderer_b.filename).to include("Copy B").and include("Sam Staffer").and include("2026")
    expect(renderer_c.filename).to include("Copy C")
  end

  # What Publication 1179 requires of a copy the IRS didn't print.
  describe "the 2026 form" do
    def words(form, copy: :recipient)
      PDF::Reader.new(StringIO.new(Tax::Form1099NecPdf.new(form, copy: copy).render)).pages.map(&:text).join(" ").squish
    end

    let(:form) do
      create(:tax_form_1099, organization: org, person: person, w9_submission: w9, tax_year: 2026, payer_phone: "312-555-0100",
             nec_box1_cents: 4_200_00, tips_cents: 340_50, tip_occupation_codes: [ "101" ])
    end

    it "has the payer's whole EIN and phone number, the boxes, the notice, and the instructions, and hides the person's tax ID" do
      text = words(form)
      expect(text).to include("Form 1099-NEC", "Nonemployee Compensation", "calendar year 2026", "Copy B, For Recipient", "OMB No. 1545-0116")
      expect(text).to include("12-3456789", "312-555-0100", "***-**-6789")
      expect(text).to include("1a", "$4,200.00", "1b", "$340.50", "101, Bartender", "Federal income tax withheld")
      expect(text).to include("This is important tax information and is being", "Instructions for Recipient", "Tipped Occupation")
      expect(text).not_to include(w9.formatted_tin)
      expect(text).not_to match(/substitute/i)
      expect(words(form, copy: :payer)).to include("Copy C, For Payer", w9.formatted_tin)
    end

    it "shows no tips on an earlier year's form, or more tips than the whole amount" do
      form.update!(tax_year: 2025)
      expect(form.reported_tips_cents).to eq(0)
      expect(words(form)).not_to include("Cash tips")

      form.update!(tax_year: 2026, adjustment_cents: -4_000_00)
      expect(form.reported_tips_cents).to eq(200_00)
    end
  end

  it "starts this year's occupations from last year's 1099" do
    create(:tax_form_1099, organization: org, person: person, tax_year: 2026, tips_cents: 100_00, tip_occupation_codes: %w[101 210], status: "filed")
    allow(Tax::YearEarnings).to receive(:for).and_return(
      person.id => Tax::YearEarnings::Result.new(person_id: person.id, paid_cents: 5_000_00, tips_cents: 250_00)
    )
    form = described_class.generate_for_year!(organization: org, tax_year: 2027).first
    expect(form).to have_attributes(tips_cents: 250_00, tip_occupation_codes: %w[101 210], needs_tip_occupation?: false)
  end

  it "exports a row to file from, with the payer's whole EIN and the recipient's whole tax ID" do
    form = create(:tax_form_1099, organization: org, person: person, w9_submission: w9,
                  nec_box1_cents: 4_200_00, status: "ready")
    csv = Tax::FilingExport.new([ form ]).to_csv
    expect(csv).to include("1099-NEC")
    expect(csv).to include("4200.00")
    expect(csv).to include(form.payer_name)
    # A masked EIN is a file the IRS can't take (found 2026-11-28).
    row = CSV.parse(csv, headers: true).first
    expect(row["Payer EIN"]).to eq("123456789")
    expect(row["Recipient tax ID type"]).to eq("SSN")
    expect(row["Recipient tax ID"]).to eq(w9.tin)
    expect(csv).not_to include("*****")
  end

  describe "how it goes out" do
    it "is sent electronically only with the W-9's consent, and mailed on paper otherwise" do
      w9.update!(e_delivery_consented_at: Time.current)
      consented = create(:tax_form_1099, organization: org, person: person, w9_submission: w9, status: "ready", recipient_e_delivery_consented: true)
      paper = create(:tax_form_1099, organization: org, person: person, w9_submission: w9, status: "ready", recipient_e_delivery_consented: false)
      no_w9 = create(:tax_form_1099, organization: org, person: person, w9_submission: nil, recipient_tin_last4: "0000")

      expect(consented).to have_attributes(electronic_delivery?: true, stage: :ready_to_send)
      expect(paper).to have_attributes(electronic_delivery?: false, stage: :ready_to_mail)
      expect(no_w9).to have_attributes(deliverable?: false, stage: :waiting_on_w9)

      consented.mark_delivered!
      paper.mark_delivered!
      expect([ consented.stage, paper.stage ]).to eq(%i[sent mailed])
    end
  end

  it "knows a corporation from its W-9" do
    expect(build(:w9_submission, tax_classification: "c_corporation")).to be_corporation
    expect(build(:w9_submission, tax_classification: "s_corporation")).to be_corporation
    expect(build(:w9_submission, tax_classification: "llc", llc_tax_class: "C")).to be_corporation
    expect(build(:w9_submission, tax_classification: "llc", llc_tax_class: "P")).not_to be_corporation
    expect(build(:w9_submission, tax_classification: "individual")).not_to be_corporation
  end
end
