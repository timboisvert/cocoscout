# frozen_string_literal: true

require "rails_helper"

# An address that bounced for good or marked an email as spam
# (EmailSuppression) gets no more ordinary mail, as it already gets no
# newsletters. What someone asked for or paid for still goes: a sign-in
# code, tickets, a receipt.
RSpec.describe EmailSuppressionInterceptor do
  let(:user) { create(:user) }
  let(:person) { create(:person, user: user, email: user.email_address) }
  let(:production) { create(:production) }

  def notice = PayoutBatchMailer.manager_notice(person, production, "<p>The payout run is ready.</p>", "A payout run is ready")

  before { ActionMailer::Base.deliveries.clear }

  it "sends ordinary mail to an address that isn't on the list, with the log's id for Mailgun" do
    message = notice.deliver_now

    expect(ActionMailer::Base.deliveries.size).to eq(1)
    log = EmailLog.last
    expect(log.delivery_status).to eq("queued")
    expect(message.mailgun_variables).to include("email_log_id" => log.id.to_s) if message.respond_to?(:mailgun_variables)
  end

  it "sends no ordinary mail to an address that bounced, and the log says why" do
    EmailSuppression.suppress!(user.email_address, reason: "bounced", source: "mailgun")

    expect(MailVolume).not_to receive(:count!)
    notice.deliver_now
    expect(ActionMailer::Base.deliveries).to be_empty
    log = EmailLog.last
    expect([ log.delivery_status, log.error_message ]).to eq([ "not_sent", "Not sent: an earlier email to this address bounced." ])
  end

  it "still sends what someone asked for, such as a welcome or a sign-in code" do
    EmailSuppression.suppress!(user.email_address, reason: "complained", source: "mailgun")

    AuthMailer.signup(user).deliver_now
    expect(ActionMailer::Base.deliveries.size).to eq(1)
    expect(EmailLog.last.delivery_status).to eq("queued")
  end
end
