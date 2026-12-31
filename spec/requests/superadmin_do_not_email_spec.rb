# frozen_string_literal: true

require "rails_helper"

# Superadmin, Do not email (Tim, 2026-12-31): the addresses nothing ordinary
# is sent to, and the one way to take an address off the list, for someone
# who pressed "spam" by mistake.
RSpec.describe "Superadmin Do not email", type: :request do
  let(:superadmin_user) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: "Password123!") }
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: "veronica@example.com", name: "Veronica Ortiz") }
  let!(:spam) { EmailSuppression.suppress!("veronica@example.com", reason: "complained", source: "mailgun") }
  let!(:bounce) { EmailSuppression.suppress!("gone@example.com", reason: "bounced", source: "mailgun") }

  def sign_in(as) = post(handle_signin_path, params: { email_address: as.email_address, password: "Password123!" })

  def page = Nokogiri::HTML(response.body)

  it "is for superadmins only" do
    sign_in(user)
    get superadmin_do_not_email_path
    expect(response).not_to have_http_status(:ok)
    expect { delete superadmin_do_not_email_address_path(spam) }.not_to change(EmailSuppression, :count)
  end

  it "lists each address with why, whose it is, and how many emails were skipped, one dot menu per row" do
    EmailLog.create!(user: user, recipient: "veronica@example.com", subject: "Your shift moved", delivery_status: "not_sent", sent_at: Time.current)
    sign_in(superadmin_user)

    get superadmin_do_not_email_path
    expect(response).to have_http_status(:ok)
    row = page.at_css("[data-suppression='#{spam.id}']")
    expect(row.text.squish).to include("veronica@example.com", "Veronica Ortiz", "Marked as spam", "Emails skipped: 1")
    expect(row.css("[data-row-actions] button[aria-haspopup='menu']").size).to eq(1)
    expect(row.css("a, button").map { |el| el.text.squish }).not_to include("Remove this address")
    expect(page.at_css("[data-suppression='#{bounce.id}']").text.squish).to include("gone@example.com", "Bounced")

    get superadmin_do_not_email_path(q: "gone")
    expect(page.css("[data-suppression]").size).to eq(1)
  end

  it "takes an address off the list, so ordinary mail goes there again" do
    sign_in(superadmin_user)

    delete superadmin_do_not_email_address_path(spam)
    expect(response).to redirect_to(superadmin_do_not_email_path)
    expect(flash[:notice]).to eq("veronica@example.com is off the list, and ordinary emails go there again.")
    expect(EmailSuppression.suppressed?("veronica@example.com")).to be(false)
    expect(EmailSuppression.suppressed?("gone@example.com")).to be(true)

    ActionMailer::Base.deliveries.clear
    PayoutBatchMailer.manager_notice(person, create(:production), "<p>Ready.</p>", "A payout run is ready").deliver_now
    expect(ActionMailer::Base.deliveries.size).to eq(1)
  end

  it "says so when Mailgun's own record couldn't be cleared" do
    allow(EmailSuppression).to receive(:clear_at_mailgun).and_return(false)
    sign_in(superadmin_user)

    delete superadmin_do_not_email_address_path(spam)
    expect(flash[:notice]).to include("is off the list", "Mailgun's own record couldn't be cleared")
  end
end
