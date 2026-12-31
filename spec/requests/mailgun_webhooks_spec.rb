# frozen_string_literal: true

require "rails_helper"

# What Mailgun saw happen to emails to followers: signed, handled once, and a
# bounce or complaint stops every organization from mailing that address.
RSpec.describe "Mailgun webhooks", type: :request do
  let(:key) { "whsec-test" }
  let(:org) { create(:organization, :pro) }
  let(:follower) { Follower.for!(org, "maria@example.com") }
  let(:email) { org.follower_emails.create!(subject: "Hi", status: "sent") }
  let!(:delivery) { email.follower_email_deliveries.create!(follower: follower, email: follower.email, status: "sent", mailgun_message_id: "abc@news.example") }

  before { allow(ENV).to receive(:[]).and_call_original; allow(ENV).to receive(:[]).with("MAILGUN_WEBHOOK_SIGNING_KEY").and_return(key) }

  def signed(event_data, signing_key: key)
    timestamp = Time.current.to_i.to_s
    token = SecureRandom.hex(16)
    { signature: { timestamp: timestamp, token: token, signature: OpenSSL::HMAC.hexdigest("SHA256", signing_key, "#{timestamp}#{token}") },
      "event-data": event_data }
  end

  it "turns away an unsigned or wrongly signed event" do
    post mailgun_webhook_path, params: signed({ id: "e1", event: "delivered" }, signing_key: "wrong"), as: :json
    expect(response).to have_http_status(:not_acceptable)
  end

  # Ordinary mail (EmailLog) carries its log's id to Mailgun, so the log
  # says what became of it.
  it "marks a logged email delivered, failed, or marked as spam" do
    log = lambda do
      EmailLog.create!(user: create(:user), recipient: "pat@example.com", subject: "Your shift moved", delivery_status: "queued", sent_at: Time.current)
    end
    delivered, failed, spam = log.call, log.call, log.call

    post mailgun_webhook_path, params: signed({ id: "l1", event: "delivered", recipient: "pat@example.com", "user-variables": { email_log_id: delivered.id.to_s } }), as: :json
    post mailgun_webhook_path, params: signed({ id: "l2", event: "failed", severity: "permanent", recipient: "pat@example.com",
                                                "delivery-status": { message: "No such mailbox" }, "user-variables": { email_log_id: failed.id.to_s } }), as: :json
    post mailgun_webhook_path, params: signed({ id: "l3", event: "complained", recipient: "pat@example.com", "user-variables": { email_log_id: spam.id.to_s } }), as: :json

    expect(delivered.reload.delivery_status).to eq("delivered")
    expect(delivered.delivered_at).to be_present
    expect([ failed.reload.delivery_status, failed.error_message ]).to eq([ "failed", "No such mailbox" ])
    expect(spam.reload.delivery_status).to eq("complained")
    expect(EmailSuppression.suppressed?("pat@example.com")).to be(true)
  end

  it "marks a delivery delivered, once" do
    payload = signed({ id: "e2", event: "delivered", recipient: "maria@example.com", "user-variables": { delivery_id: delivery.id.to_s } })
    post mailgun_webhook_path, params: payload, as: :json
    expect(delivery.reload.status).to eq("delivered")
    delivery.update!(status: "sent")
    post mailgun_webhook_path, params: payload, as: :json
    expect(delivery.reload.status).to eq("sent")
  end

  it "suppresses a permanent bounce everywhere, and finds the delivery by its message id" do
    post mailgun_webhook_path, params: signed({ id: "e3", event: "failed", severity: "permanent", recipient: "maria@example.com",
                                                message: { headers: { "message-id": "abc@news.example" } } }), as: :json
    expect(delivery.reload.status).to eq("bounced")
    expect(EmailSuppression.suppressed?("maria@example.com")).to be(true)
    expect(follower.reload.status).to eq("bounced")
    expect(Follower.emailable).not_to include(follower)
  end

  # Past 3 spam reports in 1,000, mail providers start to block a sender, so
  # the organization's sending pauses there (NewsletterGuards.check_rates!).
  it "pauses the organization's sending when a spam report takes a send past the line" do
    email.update!(recipient_count: 200)
    post mailgun_webhook_path, params: signed({ id: "e9", event: "complained", recipient: "maria@example.com", "user-variables": { delivery_id: delivery.id.to_s } }), as: :json
    expect(org.reload.newsletters_paused_at).to be_present
    expect(org.newsletters_paused_reason).to start_with("1 of the 200 people your last email went to marked it as spam.")
  end

  it "leaves sending on when a small send gets a spam report" do
    email.update!(recipient_count: 40)
    post mailgun_webhook_path, params: signed({ id: "e10", event: "complained", recipient: "maria@example.com", "user-variables": { delivery_id: delivery.id.to_s } }), as: :json
    expect(org.reload.newsletters_paused_at).to be_nil
  end

  it "ignores a temporary failure and suppresses a complaint" do
    post mailgun_webhook_path, params: signed({ id: "e4", event: "failed", severity: "temporary", recipient: "maria@example.com" }), as: :json
    expect(EmailSuppression.count).to eq(0)
    post mailgun_webhook_path, params: signed({ id: "e5", event: "complained", recipient: "maria@example.com", "user-variables": { delivery_id: delivery.id.to_s } }), as: :json
    expect(EmailSuppression.find_by(email: "maria@example.com").reason).to eq("complained")
    expect(follower.reload.status).to eq("complained")
  end
end
