# frozen_string_literal: true

require "rails_helper"

# What a buyer's ticks at checkout join (Tim, 2026-12-07): the organization's
# own lists, and a contractor's box, whose people follow the contractor.
RSpec.describe FollowCheckout do
  include ActiveJob::TestHelper

  let!(:venue) do
    create(:organization, :pro, name: "Stars and Garters", newsletter_reply_to: "box@starsandgarters.example",
                                email_mailing_address: "1 Main St, Chicago, IL 60601", welcome_email_on: true)
  end
  let!(:contractor) { create(:contractor, organization: venue, name: "Thea Example") }
  let!(:main) { MailingList.main_for!(venue) }
  let!(:box) { MailingList.create!(organization: venue, kind: "group", name: "Thea Example", contractor: contractor) }
  let(:buyer) { Follower.for!(venue, "dana@example.com", name: "Dana Whitfield") }

  before do
    FollowerTemplates.ensure!
    welcome = FollowerWelcome.email_for(venue)
    welcome.update!(subject: "Welcome", blocks: [ { "id" => "a1", "type" => "text", "html" => "<div>Glad you are here.</div>" } ])
    ActionMailer::Base.deliveries.clear
  end

  it "puts the buyer on the organization's list and on the contractor's box, and welcomes them once" do
    perform_enqueued_jobs { described_class.join!(buyer, [ main.id, box.id ]) }

    expect(buyer.mailing_lists).to contain_exactly(main, box)
    expect(buyer.following?).to be(true)
    expect(ActionMailer::Base.deliveries.map(&:subject)).to eq([ "Welcome" ])
  end

  it "does not make someone who ticked only the contractor's box a follower of the organization, and sends no welcome" do
    perform_enqueued_jobs { described_class.join!(buyer, [ box.id ]) }

    expect(buyer.mailing_lists).to eq([ box ])
    expect(buyer.following?).to be(false)
    expect(venue.followers.following).to be_empty
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(SharedFollowers.count(box)).to eq(1)
  end

  it "joins nothing for someone who unsubscribed, and never another organization's list or an archived one" do
    elsewhere = MailingList.main_for!(create(:organization, name: "Another Venue"))
    archived = venue.mailing_lists.create!(kind: "group", name: "Old", archived_at: Time.current)
    described_class.join!(buyer, [ elsewhere.id, archived.id ])
    expect(buyer.mailing_lists).to be_empty

    buyer.update!(status: "unsubscribed", unsubscribed_at: Time.current)
    described_class.join!(buyer, [ main.id, box.id ])
    expect(buyer.mailing_lists).to be_empty
  end
end
