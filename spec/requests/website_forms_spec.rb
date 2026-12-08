# frozen_string_literal: true

require "rails_helper"

# Website forms (Tim, 2026-12-07): a form on the organization's own website
# posts any fields to /f/:code; they are kept in order, emailed to the
# form's addresses, and listed under Organization settings → Integrations.
RSpec.describe "Website forms", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:organization) { create(:organization, name: "Stars & Garters", owner: user) }
  let!(:role) { create(:organization_role, :manager, user: user, organization: organization) }
  let!(:form) { organization.website_forms.create!(name: "Booking form", recipients: "club@example.com, tim@example.com") }

  let(:booking) do
    { "_subject" => "New Booking Inquiry", "_next" => "https://starsandgarterstheater.com/booking/?thanks=1", "_honey" => "",
      "name" => "Pat Doe", "email" => "pat@example.com", "phone" => "", "company" => "Pat & Co",
      "inquiry_type" => "Renting Space", "dates" => "Saturdays in April", "message" => "A show.\nTwo nights." }
  end

  describe "posting from a website" do
    it "keeps every field in order without the instructions, emails it, and goes to _next" do
      perform_enqueued_jobs do
        post website_form_post_path(form.short_code), params: booking, headers: { "Referer" => "https://www.starsandgarterstheater.com/booking/" }
      end

      expect(response).to redirect_to("https://starsandgarterstheater.com/booking/?thanks=1")
      submission = form.submissions.sole
      expect(submission.fields.map(&:first)).to eq(%w[name email phone company inquiry_type dates message])
      expect(submission.email).to eq("pat@example.com")
      expect(submission.subject).to eq("New Booking Inquiry")
      expect(form.reload.last_submitted_at).to be_present

      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to contain_exactly("club@example.com", "tim@example.com")
      expect(mail.subject).to eq("New Booking Inquiry")
      expect(mail.reply_to).to eq([ "pat@example.com" ])
      expect(mail[:from].display_names).to eq([ "Stars & Garters via CocoScout" ])
      html = mail.html_part ? mail.html_part.body.decoded : mail.body.decoded
      expect(html).to include("Inquiry type", "Renting Space", "Pat &amp; Co", "A show.<br>Two nights.", "Reply to this email to answer pat@example.com")
    end

    it "takes a field it has never seen" do
      post website_form_post_path(form.short_code), params: { "favorite_color" => "Teal" }
      expect(form.submissions.sole.fields).to eq([ %w[favorite_color Teal] ])
    end

    it "shows a thank-you page when there is no _next" do
      post website_form_post_path(form.short_code), params: booking.except("_next")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Stars &amp; Garters has your message")
    end

    it "answers JSON to a fetch" do
      post website_form_post_path(form.short_code), params: { "email" => "pat@example.com" }.to_json,
                                               headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" }
      expect(response.parsed_body).to eq("ok" => true)
      expect(response.headers["Access-Control-Allow-Origin"]).to eq("*")
      expect(form.submissions.sole.email).to eq("pat@example.com")
    end

    it "drops a bot's post without saying so" do
      post website_form_post_path(form.short_code), params: booking.merge("_honey" => "buy now")
      expect(response).to redirect_to(booking["_next"])
      expect(form.submissions).to be_empty
    end

    it "turns away a post from another website once the form names its own" do
      form.update!(website: "https://www.starsandgarterstheater.com/booking")
      expect(form.website).to eq("starsandgarterstheater.com")

      post website_form_post_path(form.short_code), params: booking, headers: { "Origin" => "https://spam.example" }
      expect(response).to have_http_status(:forbidden)
      post website_form_post_path(form.short_code), params: booking, headers: { "Origin" => "https://www.starsandgarterstheater.com" }
      expect(form.submissions.count).to eq(1)
    end

    it "posts to cocoscout.com/f/ and a five-character key from ShortKeyService" do
      expect(form.short_code).to match(/\A[A-Z0-9]{5}\z/)
      expect(form.post_url).to end_with("/f/#{form.short_code}")
      expect(ShortKeyService.find_by_key(type: :form, key: form.short_code.downcase)).to eq(form)

      post "/f/#{form.short_code.downcase}", params: booking.except("_next")
      expect(response).to have_http_status(:ok)
      expect(form.submissions.count).to eq(1)
    end

    it "is not found for an unknown address" do
      post website_form_post_path("nope"), params: booking
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the settings pages" do
    before do
      post handle_signin_path, params: { email_address: user.email_address, password: password }
      post set_organization_path(id: organization.id)
    end

    it "lists the forms on Integrations and adds one" do
      get section_manage_organization_path(organization, section: "integrations")
      expect(response.body).to include("Website forms", "1 form")
      get manage_organization_website_forms_path(organization)
      expect(response.body).to include("Booking form", "club@example.com and tim@example.com", "No submissions yet")

      post manage_organization_website_forms_path(organization), params: { website_form: { name: "Contact", recipients: "a@example.com" } }
      added = organization.website_forms.find_by!(name: "Contact")
      expect(response).to redirect_to(manage_organization_website_form_path(organization, form_id: added.id))
    end

    it "refuses an address that isn't one" do
      post manage_organization_website_forms_path(organization), params: { website_form: { name: "Contact", recipients: "nope" } }
      expect(flash[:alert]).to include("nope")
      expect(organization.website_forms.count).to eq(1)
    end

    it "shows a form's submissions and its address, and marks one done" do
      submission = form.submissions.create!(organization: organization, fields: [ %w[name Pat], %w[message Hello] ], email: "pat@example.com")
      get manage_organization_website_form_path(organization, form_id: form.id)
      expect(response.body).to include("Pat", "Hello", form.post_url)

      patch manage_organization_website_form_submission_path(organization, form_id: form.id, submission_id: submission.id), params: { done: "1" }
      expect(submission.reload).to be_handled
    end

    it "keeps another organization's forms out of reach" do
      other = create(:organization)
      theirs = other.website_forms.create!(name: "Theirs", recipients: "x@example.com")
      get manage_organization_website_form_path(organization, form_id: theirs.id)
      expect(response).to have_http_status(:not_found)
    end
  end
end
