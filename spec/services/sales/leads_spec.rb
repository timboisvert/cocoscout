# frozen_string_literal: true

require "rails_helper"

# Leads in from a sheet, and out to an organization on CocoScout.
RSpec.describe "Sales leads" do
  include ActiveJob::TestHelper

  let!(:rep) { create(:sales_rep) }

  before do
    Sales::Texts.ensure!
    travel_to Time.zone.local(2027, 1, 12, 12)
  end
  after { travel_back }

  describe "a sheet" do
    let(:csv) do
      <<~CSV
        organization,city,state,type,email,source_url_for_email,contact_name,notes
        Second Act Comedy,Cedar Falls,Iowa,comedy club,HELLO@secondact.example,secondact.example/contact,Sam Ortiz,
        Elm City Players,Elm City,NC,community theater,info@elmcityplayers.example,https://thedailypaper.example/arts,,
        The Lantern Room,Millbrook,NC,comedy club,hello@lanternroom.example,,,Two shows on Fridays
        Northgate Improv,Cedar Falls,IA,improv,,,,
        Never Again,Elm City,NC,comedy club,no@never.example,,,
        Already Here,Elm City,NC,theater,#{@owner_email},,,
        Maple Stage,Toronto,Ontario,theater,x@maple.example,,,
        State University Arts,Elm City,NC,university venue,arts@state.example,,,
        Second Act Comedy,Cedar Falls,IA,comedy club,hello@secondact.example,,,
        ,,,,,,,
      CSV
    end
    let(:import) do
      headers, rows = Sales::SheetReader.read("pilot.csv", csv)
      LeadImport.create!(filename: "pilot.csv", headers: headers, rows: rows, status: "review", source: "Websites")
    end

    before do
      @owner_email = create(:organization, owner: create(:user, email_address: "owner@alreadyhere.example")).owner.email_address
      create(:lead)
      SalesStop.create!(email: "no@never.example", reason: "unsubscribed")
    end

    it "sorts every row before anything is saved" do
      review = Sales::ImportReview.new(import)
      expect(import.columns).to include("name" => "organization", "email" => "email", "email_found_at" => "source_url_for_email", "kind" => "type")
      expect(review.rows.map(&:result)).to eq(%i[new new already new stopped on_cocoscout left_out new left_out])
      expect(review.questions.map { |row| row.values["name"] }).to eq([ "Elm City Players" ])
      expect(review.to_call).to eq(1)
      expect(Lead.count).to eq(1)
    end

    it "adds the new ones, guesses their programs, and emails nobody" do
      import.update!(answers: { "1" => "blank" })
      expect { Sales::ImportReview.new(import).add!(by: nil) }.to change(Lead, :count).by(4)
      leads = Lead.where(lead_import: import).index_by(&:name)
      expect(leads.transform_values { |lead| lead.sales_program&.key }).to eq("Second Act Comedy" => "comedy", "Elm City Players" => "community", "Northgate Improv" => "comedy", "State University Arts" => nil)
      expect(leads["Elm City Players"]).to have_attributes(nonprofit: true, email: nil, stage: "new", source: "Websites")
      expect(leads["Second Act Comedy"]).to have_attributes(email: "hello@secondact.example", state: "IA")
      expect(Lead.find_by(name: "The Lantern Room").notes).to eq("Two shows on Fridays")
      expect(SalesEmail.count).to eq(0)
      expect { Sales::ImportReview.new(import).add!(by: nil) }.to raise_error(ActiveRecord::RecordNotSaved)
      expect(import.reload.can_undo?).to be(true)
      expect { import.undo! }.to change(Lead, :count).by(-4)
    end

    it "reads an Excel file too" do
      shared = '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>organization</t></si><si><t>city</t></si><si><t>Second Act</t></si></sst>'
      sheet = '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row><row><c r="A2" t="s"><v>2</v></c><c r="C2" t="inlineStr"><is><t>Elm City</t></is></c></row></sheetData></worksheet>'
      bytes = Zip::OutputStream.write_buffer { |zip| { "xl/sharedStrings.xml" => shared, "xl/worksheets/sheet1.xml" => sheet }.each { |name, text| zip.put_next_entry(name); zip.write(text) } }.string
      expect(Sales::SheetReader.read("leads.xlsx", bytes)).to eq([ [ "organization", "Column 2", "city" ], [ [ "Second Act", "", "Elm City" ] ] ])
      expect { Sales::SheetReader.read("leads.xlsx", "not a zip") }.to raise_error(Sales::SheetReader::Unreadable)
    end
  end

  describe "signing up" do
    let(:lead) { create(:lead, stage: "emailing", sales_rep: rep, sales_program: SalesProgram.first) }
    let(:user) { create(:user, email_address: "someone@else.example") }

    it "with the lead's own link: linked, three free months, and the rep, with nothing to do" do
      lead.sales_emails.create!(kind: "program", step: 2, status: "waiting", due_on: Date.current)
      Sales::Linker.claim!(lead.token, user)
      organization = create(:organization, owner: user)
      expect(lead.reload).to have_attributes(organization: organization, stage: "signed_up")
      expect(organization.reload.comped_until.to_date).to eq(Date.new(2027, 4, 12))
      expect(organization).to be_on_paid_plan
      expect(SalesAssignment.now_for(organization)).to have_attributes(sales_rep: rep, lead: lead, starts_on: Date.new(2027, 1, 12))
      expect(lead.sales_emails.sole.status).to eq("stopped")
      second = create(:organization, owner: user)
      expect(second.reload.comped_until).to be_nil
    end

    it "with the address we wrote to, without the link, and six months for a nonprofit" do
      lead.update!(nonprofit: true)
      organization = create(:organization, owner: create(:user, email_address: "hello@lanternroom.example"))
      expect(lead.reload.organization).to eq(organization)
      expect(organization.reload.comped_until.to_date).to eq(Date.new(2027, 7, 12))
    end

    it "keeps the offer its email named, and gives none after its last day" do
      lead.update!(offer: { "months" => 4, "nonprofit_months" => 6, "ends_on" => "2027-01-31", "on" => true })
      travel_to Time.zone.local(2027, 2, 2, 12)
      Sales::Linker.claim!(lead.token, user)
      organization = create(:organization, owner: user)
      expect(lead.reload.organization).to eq(organization)
      expect(organization.reload.comped_until).to be_nil
    end

    it "asks when it only looks like a lead" do
      lead
      perform_enqueued_jobs { create(:organization, name: "the lantern room", owner: user) }
      expect(LeadMatch.waiting.sole).to have_attributes(lead: lead, reason: "It has the same name as this lead.")
      expect(lead.reload.organization).to be_nil
    end

    it "isn't claimed by one of us pressing the link, and leaves an organization with no lead alone" do
      Sales::Linker.claim!(lead.token, create(:user, email_address: User::SUPERADMIN_EMAILS.first))
      expect(lead.reload.signed_up_user).to be_nil
      organization = create(:organization, owner: user)
      expect(SalesAssignment.where(organization: organization)).to be_empty
    end
  end
end
