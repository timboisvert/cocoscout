# frozen_string_literal: true

require "rails_helper"

# The welcome email (newsletters plan, step 8): written once, sent by itself
# to each new follower who joined by themselves, once, out of the allowance.
RSpec.describe FollowerWelcome do
  include ActiveJob::TestHelper

  let(:owner) { create(:user) }
  let!(:org) do
    create(:organization, :pro, name: "Stars & Garters", owner: owner, newsletter_reply_to: "box@starsandgarters.example",
                                email_mailing_address: "1 Main St, Chicago, IL 60601", welcome_email_on: true)
  end
  let(:main) { MailingList.main_for!(org) }
  let!(:email) do
    described_class.email_for(org, created_by: owner).tap do |welcome|
      welcome.update!(subject: "Welcome, {{first_name|friend}}", blocks: [ { "id" => "a1", "type" => "text", "html" => "<div>Glad you are here.</div>" } ])
    end
  end

  def joined(address, name = nil)
    Follower.for!(org, address, name: name).tap { |follower| main.mailing_list_memberships.create!(follower: follower) }
  end

  before { ActionMailer::Base.deliveries.clear }

  it "keeps one welcome email per organization, a draft that is never among the newsletters" do
    expect(described_class.email_for(org)).to eq(email)
    expect(email).to have_attributes(kind: "welcome", status: "draft")
    expect(org.follower_emails.drafts).to be_empty
    expect(org.follower_emails.newsletters).to be_empty
  end

  it "sends once, as a counted copy, and uses one email of the allowance" do
    follower = joined("jordan@example.com", "Jordan Lee")
    expect(described_class.deliver(follower)).to eq(:sent)

    mail = ActionMailer::Base.deliveries.sole
    expect(mail.to).to eq([ "jordan@example.com" ])
    expect(mail.subject).to eq("Welcome, Jordan")
    expect(mail.html_part.body.to_s).to include("Glad you are here.")
    delivery = email.follower_email_deliveries.sole
    expect(delivery).to have_attributes(follower_id: follower.id, email: "jordan@example.com", status: "sent")
    expect(delivery.sent_at).to be_present
    expect(follower.reload.welcome_sent_at).to be_present
    expect(follower.last_emailed_at).to be_present
    # Still a draft the organization can change, with its own numbers moved.
    expect(email.reload).to have_attributes(status: "draft", recipient_count: 1, paid_emails_used: 0)
    first_sent = email.sent_at
    expect(first_sent).to be_present
    allowance = FollowerEmailAllowance.new(org)
    expect(allowance.used).to eq(1)
    expect(allowance.free_left).to eq(FollowerEmailAllowance::INCLUDED_PER_MONTH - 1)

    # Again does nothing.
    expect(described_class.deliver(follower)).to eq(:sent_before)
    expect(ActionMailer::Base.deliveries.size).to eq(1)

    # The next one counts too, and the time of the first copy stays.
    travel_to(2.days.from_now) { expect(described_class.deliver(joined("sam@example.com"))).to eq(:sent) }
    expect(email.reload).to have_attributes(recipient_count: 2, sent_at: first_sent)
  end

  it "counts on the Producer plan's included emails too" do
    org.update!(comped_indefinitely: false)
    expect(FollowerEmailAllowance.new(org)).not_to be_monthly
    described_class.deliver(joined("jordan@example.com"))
    expect(FollowerEmailAllowance.new(org).free_left).to eq(FollowerEmailAllowance::INCLUDED_TO_START - 1)
  end

  it "comes out of a pack once the included emails are gone, and never buys one" do
    sent = org.follower_emails.create!(subject: "Big one", status: "sent", sent_at: 1.hour.ago, recipient_count: 500)
    500.times.each_slice(250) do |slice|
      FollowerEmailDelivery.insert_all(slice.map { |n| { follower_email_id: sent.id, email: "p#{n}@example.com", status: "sent", sent_at: 1.hour.ago, created_at: Time.current, updated_at: Time.current } })
    end
    expect(FollowerEmailAllowance.new(org).left).to eq(0)

    follower = joined("jordan@example.com")
    expect(described_class.state(org)).to eq(:none_left)
    expect { expect(described_class.deliver(follower)).to eq(:none_left) }.not_to change(FollowerEmailBlock, :count)
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(follower.reload.welcome_sent_at).to be_nil

    org.follower_email_blocks.create!(bought_by: owner, paid_by: "bill", emails: 1_000, price_cents: 500)
    expect(described_class.deliver(follower)).to eq(:sent)
    expect(email.reload.paid_emails_used).to eq(1)
    allowance = FollowerEmailAllowance.new(org)
    expect(allowance.paid_left).to eq(999)
    expect(allowance.free_left).to eq(0)
  end

  it "waits on the switch, the words, the sender details, and a pause" do
    follower = joined("jordan@example.com")
    org.update!(welcome_email_on: false)
    expect(described_class.deliver(follower)).to eq(:off)
    org.update!(welcome_email_on: true)

    email.update!(blocks: [])
    expect(described_class.deliver(follower)).to eq(:unwritten)
    email.update!(blocks: [ { "id" => "a1", "type" => "text", "html" => "<div>Hello.</div>" } ], subject: " ")
    expect(described_class.deliver(follower)).to eq(:unwritten)
    email.update!(subject: "Welcome")

    org.update!(email_mailing_address: nil)
    expect(described_class.deliver(follower)).to eq(:details)
    org.update!(email_mailing_address: "1 Main St, Chicago, IL 60601", newsletters_paused_at: Time.current)
    expect(described_class.deliver(follower)).to eq(:paused)

    expect(ActionMailer::Base.deliveries).to be_empty
    expect(follower.reload.welcome_sent_at).to be_nil
    org.update!(newsletters_paused_at: nil)
    expect(described_class.deliver(follower)).to eq(:sent)
  end

  it "never goes to someone who unsubscribed, bounced, or is on no list" do
    gone = joined("gone@example.com").tap { |follower| follower.update!(status: "unsubscribed") }
    expect(described_class.deliver(gone)).to eq(:not_following)
    listless = Follower.for!(org, "nolist@example.com")
    expect(described_class.deliver(listless)).to eq(:not_following)
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  describe "who is welcomed" do
    it "welcomes someone who joins on the sign-up page, once, and not someone already following" do
      expect { FollowerSignup.confirm!(main, "new@example.com") }.to have_enqueued_job(FollowerWelcomeJob).once
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries.sole.to).to eq([ "new@example.com" ])
      expect { FollowerSignup.confirm!(main, "new@example.com") }.not_to have_enqueued_job(FollowerWelcomeJob)

      kids = org.mailing_lists.create!(name: "Kids shows", kind: "group")
      joined("old@example.com")
      expect { FollowerSignup.confirm!(kids, "old@example.com") }.not_to have_enqueued_job(FollowerWelcomeJob)
    end

    it "welcomes someone who follows from the ticket page" do
      expect { TicketPageFollow.confirm!(org, "page@example.com") }.to have_enqueued_job(FollowerWelcomeJob).once
    end

    it "welcomes a buyer who ticked a box at checkout, and not one who ticked nothing" do
      TicketingProfile.for(org).update!(enabled: true, slug: "starsandgarters")
      show = create(:show, production: create(:production, organization: org), date_and_time: 5.days.from_now)
      listing = TicketListing.create!(show: show, status: "on_sale")
      ticked = create(:ticket_order, organization: org, ticket_listing: listing, status: "paid", paid_at: Time.current, buyer_email: "ticked@example.com", follow_list_ids: [ main.id ])
      plain = create(:ticket_order, organization: org, ticket_listing: listing, status: "paid", paid_at: Time.current, buyer_email: "plain@example.com", follow_list_ids: [])
      expect { FollowTicketBuyerJob.perform_now(ticked.id) }.to have_enqueued_job(FollowerWelcomeJob).once
      expect { FollowTicketBuyerJob.perform_now(plain.id) }.not_to have_enqueued_job(FollowerWelcomeJob)
    end

    it "never welcomes someone added by hand, pasted, or uploaded" do
      intake = FollowerIntake.new(main)
      expect { intake.add!(FollowerIntake.parse("Rosa, rosa@example.com"), kind: "manual") }.not_to have_enqueued_job(FollowerWelcomeJob)
      expect { intake.add!(FollowerIntake.parse("tom@example.com\nann@example.com"), kind: "paste") }.not_to have_enqueued_job(FollowerWelcomeJob)
      expect { intake.add!(FollowerIntake.parse("up@example.com"), kind: "upload") }.not_to have_enqueued_job(FollowerWelcomeJob)
    end

    it "queues nothing while the switch is off" do
      org.update!(welcome_email_on: false)
      expect { FollowerSignup.confirm!(main, "new@example.com") }.not_to have_enqueued_job(FollowerWelcomeJob)
    end
  end
end
