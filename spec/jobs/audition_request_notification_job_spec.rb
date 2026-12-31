# frozen_string_literal: true

require "rails_helper"

# Audition settings says what people auditioning receive: "A confirmation
# when they send their audition request". This is that confirmation, from
# CocoScout, whether or not the team is notified of each new request.
RSpec.describe AuditionRequestNotificationJob do
  let(:org) { create(:organization, :pro, name: "Stars and Garters") }
  let(:production) { create(:production, organization: org, name: "Comic-Tease!") }
  let(:cycle) { create(:audition_cycle, :video_upload, production: production, organization: org, active: true, notify_on_submission: false) }
  let(:dana) { create(:person, name: "Dana Morris", user: create(:user)) }
  let(:request_for_dana) { create(:audition_request, audition_cycle: cycle, requestable: dana) }

  before { AuditionNotify.ensure! }

  it "confirms to the performer that their audition request arrived" do
    expect { described_class.perform_now(request_for_dana.id) }.to change { Notification.where(user: dana.user).count }.by(1)

    notice = Notification.where(user: dana.user).last
    expect(notice.kind).to eq("audition_request_received")
    expect(notice.title).to eq("Your audition request for #{cycle.display_name} arrived.")
    expect(notice.body.to_s).to include("Hi Dana", "will be in touch when there's news")
  end

  it "sends nothing to someone with no account" do
    guest = create(:audition_request, audition_cycle: cycle, requestable: create(:person, name: "No Account", user: nil))

    expect { described_class.perform_now(guest.id) }.not_to change(Notification, :count)
  end
end
