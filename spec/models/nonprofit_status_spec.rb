# frozen_string_literal: true

require "rails_helper"

# Being a nonprofit is stated once, on the organization, and read everywhere
# through NonprofitStatus (Tim, 2026-12-26).
RSpec.describe NonprofitStatus do
  let(:org) { create(:organization, name: "Riverside Players") }
  let(:status) { org.nonprofit_status }

  def say(kind, **details)
    status.answer!(true, details: { kind: kind }.merge(details), payer: { legal_name: "Riverside Players, Inc.", ein: "36-4471902", state: "Florida" })
    org.reload.nonprofit_status
  end

  it "starts as No, with nothing that a nonprofit gets" do
    expect(status.nonprofit?).to be(false)
    expect(status.deductible?).to be(false)
    expect(status.files_990?).to be(false)
    expect(status.receipt_sentence).to be_nil
    expect(status.public_line).to be_nil
    expect(status.year_start_month).to eq(1)
    expect(status.certificate).to be_nil
  end

  it "keeps the legal name, EIN, and state in the payer details, and words them" do
    said = say("c3")
    expect(org.tax_setting).to have_attributes(legal_name: "Riverside Players, Inc.", ein: "364471902", state: "FL")
    expect(said).to have_attributes(legal_name: "Riverside Players, Inc.", ein_words: "36-4471902", state_name: "Florida", kind_title: "A 501(c)(3)")
    expect(org.nonprofit_profile.answered_at).to be_present
  end

  it "says tax-deductible only for the kinds whose donations are" do
    expect(say("c3").receipt_sentence).to eq("Riverside Players, Inc. is a 501(c)(3) organization, EIN 36-4471902. No goods or services were provided in exchange for this donation.")
    expect(say("exempt_body").receipt_sentence).to eq("Riverside Players, Inc. is a tax-exempt organization, EIN 36-4471902, and donations to it are tax-deductible as the law allows. No goods or services were provided in exchange for this donation.")
    expect(say("sponsored").receipt_sentence).to be_nil
    expect(say("other").receipt_sentence).to be_nil
    expect(say(nil).receipt_sentence).to be_nil
  end

  it "knows which kinds file a Form 990 of their own" do
    expect(%w[c3 exempt_body sponsored other].index_with { |kind| say(kind).files_990? }).to eq("c3" => true, "exempt_body" => false, "sponsored" => false, "other" => true)
    expect(say(nil).files_990?).to be(true)
  end

  it "words a benefit ticket's statement with what is deductible" do
    expect(say("c3").benefit_sentence(deductible_cents: 110_00)).to eq(
      "Riverside Players, Inc. is a 501(c)(3) organization, EIN 36-4471902. The amount of your payment that is deductible for federal income tax is limited to $110.00, what you paid less the value of what you received."
    )
    expect(say("other").benefit_sentence(deductible_cents: 110_00)).to be_nil
  end

  it "runs the year from the month a nonprofit says it starts" do
    said = say("c3", year_start_month: 7)
    expect(said.year_containing(Date.new(2026, 12, 25))).to eq(Date.new(2026, 7, 1)..Date.new(2027, 6, 30))
    expect(said.year_containing(Date.new(2026, 3, 1))).to eq(Date.new(2025, 7, 1)..Date.new(2026, 6, 30))
    expect(said.year_name(said.year_containing(Date.new(2026, 12, 25)))).to eq("Year ending June 30, 2027")
    calendar = say("c3", year_start_month: 1)
    expect(calendar.year_name(calendar.year_containing(Date.new(2026, 12, 25)))).to eq("2026")
  end

  it "keeps what was entered when the answer goes back to No, and reads as No" do
    say("c3", year_start_month: 7, signer_name: "Lucille Tran", signer_title: "Board president")
    status.answer!(false)
    again = org.reload.nonprofit_status
    expect(again.nonprofit?).to be(false)
    expect(again.kind).to be_nil
    expect(again.year_start_month).to eq(1)
    expect(again.receipt_sentence).to be_nil
    expect(org.nonprofit_profile).to have_attributes(kind: "c3", signer_name: "Lucille Tran")
  end

  it "reads the state's certificate once its number is on file" do
    say("c3")
    org.nonprofit_profile.update!(exemption_state: "FL", exemption_number: "85-8012345678C-9", exemption_expires_on: Date.new(2029, 3, 31))
    certificate = org.reload.nonprofit_status.certificate
    expect(certificate.words).to eq("Florida, number 85-8012345678C-9, good until March 31, 2029")
    expect(certificate.expired?(Date.new(2029, 4, 1))).to be(true)
  end

  # The base of the tree: one answer. A second nonprofit flag anywhere is a
  # second place to ask, and the two will disagree.
  describe "the one answer" do
    let(:schema) { Rails.root.join("db/schema.rb").read }

    it "is the only nonprofit column an organization's records have" do
      columns = schema.scan(/create_table "(\w+)".*?\n  end/m).flatten.flat_map do |table|
        body = schema[/create_table "#{table}".*?\n  end/m]
        body.scan(/t\.\w+ "(\w*(?:nonprofit|501c3|tax_exempt_org)\w*)"/).flatten.map { |column| "#{table}.#{column}" }
      end
      # leads.nonprofit is what CocoScout's own sales notes say about a lead.
      # The two marked "old" are unread and go in a later release.
      expect(columns).to contain_exactly("organizations.nonprofit", "organizations.books_nonprofit", "leads.nonprofit")
    end

    it "is never read from the two switches it replaced" do
      old = Dir[Rails.root.join("app/**/*.{rb,erb}")].select { |path| File.read(path).match?(/books_nonprofit|donation_tax_receipts/) }
      expect(old.map { |path| Pathname(path).relative_path_from(Rails.root).to_s }).to contain_exactly("app/models/organization.rb", "app/models/ticketing_profile.rb")
    end
  end
end
