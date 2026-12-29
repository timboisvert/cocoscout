# frozen_string_literal: true

require "rails_helper"

# Sales in Superadmin, and the two public pages its emails link to.
RSpec.describe "Superadmin sales", type: :request do
  let(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: "Password123!") }
  let(:rep) { create(:sales_rep, user: superadmin) }
  let!(:gmail) { sales_ready(rep) }
  let(:lead) { create(:lead, stage: "chosen", sales_rep: rep, sales_program: SalesProgram.find_by(key: "comedy")) }

  def sign_in(user) = post(handle_signin_path, params: { email_address: user.email_address, password: "Password123!" })

  it "is closed to everyone but superadmins" do
    sign_in create(:organization, owner: create(:user, password: "Password123!")).owner
    [ superadmin_sales_path, superadmin_sales_leads_path, superadmin_sales_texts_path, superadmin_sales_commission_path, superadmin_sales_settings_path ].each do |path|
      get path
      expect(response).to redirect_to(my_dashboard_path)
    end
  end

  describe "the sales domain" do
    let(:unsubscribe) { "/u/#{Sales::Unsubscribe.token('hello@lanternroom.example')}" }

    it "answers only a lead's link and the unsubscribe page" do
      [ "sales.example", "www.sales.example" ].each do |domain|
        host! domain
        [ "/l/#{lead.token}", unsubscribe ].each do |path|
          get path
          expect(response).to have_http_status(:ok), path
          # Everything the page loads from its own address is a file.
          own = Nokogiri::HTML(response.body).css("link[href^='/'], script[src^='/'], img[src^='/']").map { |tag| tag["href"] || tag["src"] }
          expect(own.reject { |address| address.start_with?("/assets/") || Rails.public_path.join(address.delete_prefix("/")).file? }).to be_empty
        end
        { "/" => "/", "/signin" => "/signin", "/ticketing?from=sales" => "/ticketing?from=sales", "/superadmin/sales.html" => "/superadmin/sales.html" }.each do |path, ours|
          get path
          expect(response).to redirect_to("https://cocoscout.com#{ours}")
        end
      end
      post handle_signin_path, params: { email_address: superadmin.email_address, password: "Password123!" }
      expect(response).to redirect_to("https://cocoscout.com#{handle_signin_path}")
      post unsubscribe, params: { "List-Unsubscribe" => "One-Click" }
      expect(response).to have_http_status(:ok)
      expect(SalesStop.stopped?("hello@lanternroom.example")).to be(true)
    end

    it "changes nothing on cocoscout.com" do
      get "/signin"
      expect(response).to have_http_status(:ok)
    end
  end

  context "when signed in" do
    before { sign_in superadmin }

    it "opens every page" do
      lead
      text = Sales::Texts.for_step(SalesProgram.first, 3)
      [ superadmin_sales_path, superadmin_sales_settings_path, superadmin_sales_offer_path, superadmin_sales_commission_path, superadmin_sales_commission_path(format: :csv), superadmin_sales_emails_path,
        superadmin_sales_today_path, superadmin_sales_follow_ups_path, superadmin_sales_program_path(SalesProgram.first), superadmin_sales_texts_path, edit_superadmin_sales_text_path(text),
        edit_superadmin_sales_text_path(Sales::Texts.footer), superadmin_sales_text_versions_path(text), superadmin_sales_leads_path, superadmin_sales_leads_path(calls: 1), new_superadmin_sales_lead_path,
        superadmin_sales_lead_path(lead), edit_superadmin_sales_lead_path(lead), reply_superadmin_sales_lead_path(lead), new_superadmin_sales_sheet_path, superadmin_path, organization_detail_path(create(:organization)) ].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
      end
    end

    it "explains the limit wherever it's shown" do
      [ superadmin_sales_path, superadmin_sales_emails_path, superadmin_sales_today_path ].each do |path|
        get path
        page = Nokogiri::HTML(response.body)
        window = page.at_css("[data-controller='help-modal']")
        expect(window.at_css("button[data-action='click->help-modal#open']").text.strip).to eq("Why?")
        expect(window.at_css("[data-help-modal-target='modal']").text.squish).to include("10 emails per working day, then go to 15, 20, 25, and 30")
      end
    end

    it "changes a text, and shows it as it's written" do
      text = Sales::Texts.for_step(SalesProgram.find_by(key: "comedy"), 2)
      post superadmin_sales_text_preview_path(text), params: { body: "Hello {{organization}}. <b>x</b>" }
      expect(response.body).to include("Hello The Lantern Room. &lt;b&gt;x&lt;/b&gt;", "1 Example Street")
      patch superadmin_sales_text_path(text), params: { body: "Hello {{organization}}." }
      expect(text.reload.body).to eq("Hello {{organization}}.")
      patch superadmin_sales_text_path(text), params: { body: "Hello {{nobody}}." }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Hello {{nobody}}.")
      post superadmin_sales_text_version_path(text, Sales::Texts.versions(text).first)
      expect(text.reload.body).to start_with("Hello,\n\nOne more thing")
      get content_template_edit_path(text)
      expect(response).to redirect_to(edit_superadmin_sales_text_path(text))
    end

    # Tim, 2026-12-29: the sales texts are rich text.
    it "keeps a text as rich text, shows it formatted, and sends it formatted with a plain copy" do
      text = Sales::Texts.for_step(SalesProgram.find_by(key: "comedy"), 1)
      get edit_superadmin_sales_text_path(text)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("trix-editor[input='body']")).to be_present
      expect(page.at_css("input#body")["value"]).to start_with("<div>")

      rich = %(<div>Hi <strong>{{first_name}}</strong>,<br><br>{{sentence}}</div><ul><li>See <a href="https://cocoscout.com/ticketing">the pictures</a></li></ul><script>x()</script>)
      post superadmin_sales_text_preview_path(text), params: { subject: "Hi", body: rich }
      expect(response.body).to include("<strong>Priya</strong>", "the pictures</a>", "Your Friday open mic")
      expect(response.body).not_to include("x()")
      patch superadmin_sales_text_path(text), params: { subject: "Hi {{organization}}", body: rich }
      expect(text.reload.body).to include("<strong>{{first_name}}</strong>")
      expect(text.body).not_to include("script")

      post superadmin_sales_text_test_path(text), params: { subject: "Hi", body: rich }
      mail = gmail.sent.sole[:mail]
      expect(mail.html_part.body.decoded).to include("<strong>Priya</strong>", %(<a href="https://cocoscout.com/ticketing">the pictures</a>))
      expect(mail.text_part.body.decoded).to include("Hi Priya,", "- See the pictures (https://cocoscout.com/ticketing)")
      expect(mail.text_part.body.decoded).not_to include("<strong>", "<div>")
    end

    it "sends a test to the rep, and to no lead" do
      text = Sales::Texts.for_step(SalesProgram.find_by(key: "comedy"), 1)
      post superadmin_sales_text_test_path(text), params: { subject: "Hi {{organization}}", body: "{{sentence}}" }
      expect(gmail.sent.sole[:mail]).to have_attributes(to: [ "andie@sales.example" ], subject: "Test: Hi The Lantern Room")
    end

    it "approves a first email with its sentence" do
      travel_to Time.zone.local(2027, 1, 5, 11) do
        lead
        get superadmin_sales_today_path
        expect(response.body).to include("To The Lantern Room", "Your sentence goes here.")
        post superadmin_sales_approve_path(lead), params: { sentence: "" }
        expect(SalesEmail.count).to eq(0)
        post superadmin_sales_approve_path(lead), params: { sentence: "Your open mic is in its ninth year." }
        expect(lead.sales_emails.sole).to have_attributes(status: "approved", body: include("ninth year"))
      end
    end

    it "adds a sheet from its file to its leads" do
      file = Rack::Test::UploadedFile.new(StringIO.new("organization,city,state,type,email\nSecond Act,Cedar Falls,IA,comedy club,a@secondact.example\n"), "text/csv", original_filename: "pilot.csv")
      post superadmin_sales_sheets_path, params: { file: file }
      import = LeadImport.sole
      get superadmin_sales_sheet_path(import)
      patch superadmin_sales_sheet_path(import), params: { columns: import.columns, source: "Websites" }
      get superadmin_sales_sheet_path(import)
      expect(response.body).to include("Add 1 lead")
      post superadmin_sales_sheet_add_path(import)
      expect(Lead.sole).to have_attributes(name: "Second Act", source: "Websites", stage: "new")
      post bulk_superadmin_sales_leads_path, params: { ids: [ Lead.sole.id ], do: "choose" }
      expect(Lead.sole).to have_attributes(stage: "chosen", sales_rep: rep)
    end

    it "answers a lead from its page, and marks a month as paid" do
      lead.sales_emails.create!(kind: "received", status: "came_in", from_email: lead.email, body: "How much?", subject: "Re: Hi", sent_at: Time.current, gmail_thread_id: "t1")
      post reply_superadmin_sales_lead_path(lead), params: { to: lead.email, body: "It's $29 per month.", do: "send" }
      expect(gmail.sent.sole).to include(thread: "t1")
      month = CommissionMonth.create!(sales_rep: rep, month: Date.new(2027, 1, 1), closed_at: Time.current, earned_cents: 2_440)
      post superadmin_sales_commission_paid_path(month), params: { paid_on: "2027-02-08", paid_how: "bank_transfer" }
      expect(month.reload).to have_attributes(paid_on: Date.new(2027, 2, 8), paid_how: "bank_transfer")
    end

    it "gives an organization a rep, and ends it" do
      organization = create(:organization)
      post organization_sales_rep_path(organization), params: { rep: rep.id, starts_on: Date.current.iso8601 }
      expect(SalesAssignment.now_for(organization).sales_rep).to eq(rep)
      delete organization_sales_rep_path(organization), params: { ends_on: Date.current.iso8601 }
      expect(SalesAssignment.now_for(organization)).to be_nil
    end
  end

  describe "the pages an email links to" do
    it "shows the lead its own free months, and remembers who it is at sign-up" do
      get lead_link_path(lead.token)
      expect(response.body).to include("Three months of CocoScout Pro, free for The Lantern Room")
      expect(response.body).not_to include("Stripe")
      get signup_path(intent: "producer", lead: lead.token)
      expect(session[:signup_lead]).to eq(lead.token)
      lead.update!(nonprofit: true)
      get lead_link_path(lead.token)
      expect(response.body).to include("Six months of CocoScout with no monthly fee")
      get lead_link_path("nobody1234")
      expect(response).to have_http_status(:redirect)
    end

    it "unsubscribes with one press, for good, and only undoes its own" do
      token = Sales::Unsubscribe.token(lead.email)
      get sales_unsubscribe_path(token: token)
      expect(SalesStop.count).to eq(0)
      post sales_unsubscribe_path(token: token), params: { "List-Unsubscribe" => "One-Click" }
      expect(response).to have_http_status(:ok)
      expect(lead.reload.stage).to eq("unsubscribed")
      post sales_resubscribe_path(token: token)
      expect(SalesStop.count).to eq(0)
      expect(lead.reload.stage).to eq("not_now")
      get sales_unsubscribe_path(token: "forged")
      expect(response).to have_http_status(:redirect)
    end
  end
end
