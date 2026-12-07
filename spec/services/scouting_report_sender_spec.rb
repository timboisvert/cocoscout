# frozen_string_literal: true

require "rails_helper"

# Sending an issue of The Scouting Report: a test first, CocoScout's
# mailing address set, one copy per reader, now or at a set time, and never
# counted against an organization.
RSpec.describe ScoutingReportSender, :scouting do
  include ActiveJob::TestHelper

  let(:maria) { runner("Maria Okafor") }
  let(:sam) { runner("Sam Reyes") }
  let!(:pro) { create(:organization, :pro, name: "Stars & Garters", owner: maria) }
  let!(:producer) { create(:organization, name: "The Holly Problem", owner: sam) }
  let(:superadmin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first) }

  before { ActionMailer::Base.deliveries.clear }

  describe ".test!" do
    it "sends the draft as it is to each address, written as the chosen organization's owner, and remembers it" do
      email = new_issue
      perform_enqueued_jobs { described_class.test!(email, addresses: [ "one@example.com", "two@example.com" ], organization: pro, note: "Read the second paragraph") }

      expect(ActionMailer::Base.deliveries.map(&:to).flatten).to contain_exactly("one@example.com", "two@example.com")
      mail = ActionMailer::Base.deliveries.first
      expect(mail.subject).to eq("[Test] Newsletters are here")
      html = html_of(mail)
      expect(html).to include("This is a test of The Scouting Report").and include("the owner of Stars &amp; Garters (Pro)").and include("Read the second paragraph")
      expect(html).to include("Hi Maria").and include("Only on Pro")
      expect(html).not_to include("Only on Producer")
      expect(email.reload.targets["tested_to"]).to eq([ "one@example.com", "two@example.com" ])
      expect(ScoutingReport.tested?(email)).to be(true)
    end

    it "turns away a bad address, too many, and an issue with nothing in it" do
      email = new_issue
      expect { described_class.test!(email, addresses: [ "not an address" ]) }.to raise_error(described_class::Error, /isn't an email address/)
      expect { described_class.test!(email, addresses: (1..6).map { |n| "t#{n}@example.com" }) }.to raise_error(described_class::Error, /5 addresses at most/)
      expect { described_class.test!(new_issue(subject: ""), addresses: [ "t@example.com" ]) }.to raise_error(described_class::Error, "Add a subject first.")
      expect { described_class.test!(new_issue(blocks: []), addresses: [ "t@example.com" ]) }.to raise_error(described_class::Error, "Write something first.")
    end

    it "sends a test to the superadmins who have an account, read from the list and never written here" do
      superadmin
      expect(described_class.superadmin_addresses).to eq([ User::SUPERADMIN_EMAILS.first ])
    end
  end

  describe ".send!" do
    it "is refused until CocoScout's mailing address is set and a test of the issue as it is now has gone" do
      email = new_issue
      expect { described_class.send!(email, superadmin) }.to raise_error(described_class::Error, /mailing address first/)

      ScoutingReport.postal_address = "123 Example St, Chicago, IL 60601"
      expect { described_class.send!(email, superadmin) }.to raise_error(described_class::Error, /Send a test first/)

      described_class.test!(email, addresses: [ "tester@example.com" ])
      email.reload.update!(subject: "Changed after the test")
      expect { described_class.send!(email, superadmin) }.to raise_error(described_class::Error, /changed since the last test/)
      expect(email.reload.status).to eq("draft")
      expect(FollowerEmailDelivery.count).to eq(0)
    end

    it "queues one copy per reader, written for their organization, and starts the send" do
      email = ready_issue
      expect { described_class.send!(email.reload, superadmin) }.to have_enqueued_job(ScoutingReportSendJob).with(email.id)

      expect(email.reload).to have_attributes(status: "sending", recipient_count: 2, sent_by: superadmin)
      copies = email.follower_email_deliveries.order(:email).to_a
      expect(copies.map { |copy| [ copy.user, copy.organization, copy.status, copy.follower_id ] })
        .to contain_exactly([ maria, pro, "queued", nil ], [ sam, producer, "queued", nil ])
      expect { described_class.send!(email, superadmin) }.to raise_error(described_class::Error, "This issue was already sent.")
    end

    it "is refused when nobody matches" do
      email = ready_issue(targets: { "sold_tickets" => "yes" })
      expect { described_class.send!(email.reload, superadmin) }.to raise_error(described_class::Error, /Nobody matches/)
    end

    it "uses none of an organization's emails and none of the month's limit on emails to followers" do
      email = ready_issue
      described_class.send!(email.reload, superadmin)

      expect(FollowerEmailDelivery.count).to eq(2)
      expect(FollowerEmailAllowance.platform_used).to eq(0)
      expect(FollowerEmailAllowance.new(pro).sent).to eq(0)
    end

    it "waits for a set time, and goes then to whoever matches then" do
      email = ready_issue
      at = 2.days.from_now.change(min: 0)
      expect { described_class.send!(email.reload, superadmin, at: at) }.not_to have_enqueued_job(ScoutingReportSendJob)
      expect(email.reload).to have_attributes(status: "scheduled", scheduled_by: superadmin)
      expect(email.scheduled_at).to be_within(1.second).of(at)
      expect(email.follower_email_deliveries).to be_empty

      lee = runner("Lee Park")
      create(:organization, name: "Third House", owner: lee)
      travel_to(at + 1.minute) { FollowerEmailScheduleJob.perform_now }
      expect(email.reload.status).to eq("sending")
      expect(email.follower_email_deliveries.pluck(:user_id)).to contain_exactly(maria.id, sam.id, lee.id)
    end

    it "turns away a time that has passed or is too far off" do
      email = ready_issue
      expect { described_class.send!(email.reload, superadmin, at: 1.minute.ago) }.to raise_error(described_class::Error, /hasn't passed/)
      expect { described_class.send!(email, superadmin, at: 120.days.from_now) }.to raise_error(described_class::Error, /next 90 days/)
    end

    it "takes a scheduled issue that can no longer go back to drafts, with the reason" do
      email = ready_issue
      described_class.send!(email.reload, superadmin, at: 1.day.from_now)
      email.update_columns(subject: "Changed while it waited")

      travel_to(2.days.from_now) { FollowerEmailScheduleJob.perform_now }
      expect(email.reload).to have_attributes(status: "draft", scheduled_at: nil)
      expect(email.sent_back_note).to match(/changed since the last test/)
      expect(email.follower_email_deliveries).to be_empty
    end

    it "leaves an organization's own scheduled newsletter to its own sender" do
      scouting = ready_issue
      described_class.send!(scouting.reload, superadmin, at: 1.day.from_now)
      expect(FollowerEmailSender).not_to receive(:send_scheduled!)
      travel_to(2.days.from_now) { FollowerEmailScheduleJob.perform_now }
      expect(scouting.reload.status).to eq("sending")
    end
  end
end
