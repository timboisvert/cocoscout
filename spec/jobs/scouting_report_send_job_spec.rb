# frozen_string_literal: true

require "rails_helper"

# Sending an issue's copies: stamped sent only once the mail service took
# them, a failed copy tried again on a later pass, safe to run twice, and a
# notification to each reader when the issue is out.
RSpec.describe ScoutingReportSendJob, :scouting do
  include ActiveJob::TestHelper

  let(:maria) { runner("Maria Okafor") }
  let(:sam) { runner("Sam Reyes") }
  let!(:pro) { create(:organization, :pro, name: "Stars & Garters", owner: maria) }
  let!(:producer) { create(:organization, name: "The Holly Problem", owner: sam) }
  let(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first) }
  let(:email) { ready_issue.tap { |issue| ScoutingReportSender.send!(issue.reload, superadmin) } }

  before { ActionMailer::Base.deliveries.clear }

  it "sends each reader their own copy, keeps the mail service's number for it, and marks the issue sent" do
    email
    ActionMailer::Base.deliveries.clear
    described_class.perform_now(email.id)

    expect(email.reload.status).to eq("sent")
    copies = email.follower_email_deliveries.to_a
    expect(copies.map(&:status)).to all(eq("sent"))
    expect(copies.map(&:sent_at)).to all(be_present)
    expect(copies.map(&:mailgun_message_id)).to all(be_present)
    expect(ActionMailer::Base.deliveries.map(&:to).flatten).to contain_exactly(maria.email_address, sam.email_address)
  end

  it "sends nothing twice when it runs again" do
    email
    ActionMailer::Base.deliveries.clear
    described_class.perform_now(email.id)
    expect { described_class.perform_now(email.id) }.not_to(change { ActionMailer::Base.deliveries.size })
    email.update_columns(status: "sending")
    expect { described_class.perform_now(email.id) }.not_to(change { ActionMailer::Base.deliveries.size })
  end

  it "skips someone who stopped the report or bounced after the send was confirmed" do
    email
    maria.update!(scouting_report_stopped_at: Time.current)
    EmailSuppression.suppress!(sam.email_address, reason: "bounced", source: "mailgun")
    ActionMailer::Base.deliveries.clear
    described_class.perform_now(email.id)

    expect(email.follower_email_deliveries.pluck(:status)).to eq(%w[skipped skipped])
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(email.reload.status).to eq("sent")
  end

  it "never stamps a copy sent when the mail service refused it, and tries it again on a later pass" do
    email
    calls = 0
    allow(ScoutingReportMailer).to receive(:issue).and_wrap_original do |original, delivery|
      calls += 1
      raise "Mailgun said no" if delivery.user_id == sam.id && calls <= 2

      original.call(delivery)
    end

    expect { described_class.perform_now(email.id) }.to have_enqueued_job(described_class).with(email.id, 2)
    sams = email.follower_email_deliveries.find_by(user: sam)
    expect(sams).to have_attributes(status: "queued", sent_at: nil)
    expect(email.follower_email_deliveries.find_by(user: maria).status).to eq("sent")
    expect(email.reload.status).to eq("sending")

    described_class.perform_now(email.id, 2)
    expect(sams.reload).to have_attributes(status: "sent", error: nil)
    expect(email.reload.status).to eq("sent")
  end

  it "gives up on a copy after three passes, with the reason, and still finishes the issue" do
    email
    allow(ScoutingReportMailer).to receive(:issue).and_wrap_original do |original, delivery|
      raise "Mailgun said no" if delivery.user_id == sam.id

      original.call(delivery)
    end

    described_class.perform_now(email.id)
    described_class.perform_now(email.id, 2)
    expect { described_class.perform_now(email.id, 3) }.not_to have_enqueued_job(described_class)
    expect(email.follower_email_deliveries.find_by(user: sam)).to have_attributes(status: "failed", sent_at: nil, error: "Mailgun said no")
    expect(email.reload.status).to eq("sent")
  end

  it "notifies each reader in the app that the issue is out, once, with a link to its page" do
    email
    perform_enqueued_jobs { described_class.perform_now(email.id) }

    notices = Notification.where(kind: "scouting_report_out")
    expect(notices.map(&:user)).to contain_exactly(maria, sam)
    expect(notices.first).to have_attributes(title: "The Scouting Report: Newsletters are here", category: "scouting_report",
                                             path: "/scouting-report/#{email.id}-newsletters-are-here")
    expect { ScoutingReportNotifyJob.perform_now(email.id) }.not_to(change { Notification.count })
  end
end
