# frozen_string_literal: true

require "rails_helper"

# Decide and Notify (1.5.3, Tim 2026-12-19): one decision per person in an
# audition sets What they do and Good for, talent pools, dates and parts, or
# Not this time; pools and the cast page change when it is saved, and the
# person hears only from Notify, one message with all their news.
RSpec.describe "Deciding and notifying in an audition", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, name: "Comic-Tease!") }
  let!(:cycle) { create(:audition_cycle, :video_upload, production: production, active: true) }
  let(:dana) { create(:person, name: "Dana Morris", user: create(:user)) }
  let!(:request_for_dana) { create(:audition_request, audition_cycle: cycle, requestable: dana) }
  let!(:pool) { TalentPool.find_by(production: production) || create(:talent_pool, production: production) }
  let!(:shared) { create(:talent_pool, :for_any, organization: org, name: "Burlesque performers") }
  let!(:show) { create(:show, production: production, date_and_time: 2.weeks.from_now.change(hour: 20)) }
  let!(:fan_dancer) { create(:role, production: production, name: "Fan dancer") }

  before do
    org.people << dana
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def page = Nokogiri::HTML(response.body)

  it "opens Decide in the right column, with each list chosen in a window" do
    get manage_audition_person_decide_path(cycle, dana), headers: { "Turbo-Frame" => "audition-side" }

    expect(response).to have_http_status(:ok)
    decide = page.at_css("[data-decide]")
    expect(decide.css("[data-pick]").map { |part| part["data-pick"] }).to eq(%w[does good_for pools cast])
    pools = decide.at_css("[data-pick='pools']")
    expect(pools.css("input[type=checkbox]").map { |box| box["data-words"] }).to contain_exactly("Comic-Tease!", "Burlesque performers")
    expect(pools.at_css("[data-pick-target='sheet']")["class"]).to include("hidden")
    expect(decide.text).to include("Not this time", "Save the decision")
  end

  it "saves the labels, puts them in pools, casts them, and leaves them unnotified" do
    patch manage_audition_person_decide_path(cycle, dana),
          params: { does: [ "Burlesque", "Host" ], good_for: [ "Comedy nights" ], pool_ids: [ pool.id, shared.id ], casts: [ "#{show.id}:#{fan_dancer.id}" ] }

    expect(response).to redirect_to(manage_audition_path(cycle, person: dana.id))
    decision = AuditionDecision.find_by!(audition_cycle: cycle, person: dana)
    expect(decision.notified_at).to be_nil
    expect(CastingLabels.new(org).names_by_person([ dana.id ], CastingLabel::DOES)[dana.id]).to contain_exactly("Burlesque", "Host")
    expect(pool.reload.people).to include(dana)
    expect(shared.reload.people).to include(dana)
    expect(ShowPersonRoleAssignment.exists?(show: show, role: fan_dancer, assignable: dana)).to be(true)
  end

  it "takes the pools and dates back when the decision changes to Not this time" do
    patch manage_audition_person_decide_path(cycle, dana), params: { pool_ids: [ pool.id ], casts: [ "#{show.id}:#{fan_dancer.id}" ] }
    patch manage_audition_person_decide_path(cycle, dana), params: { not_this_time: "1", pool_ids: [ pool.id ] }

    decision = AuditionDecision.find_by!(audition_cycle: cycle, person: dana)
    expect(decision).to be_not_this_time
    expect(pool.reload.people).not_to include(dana)
    expect(ShowPersonRoleAssignment.exists?(show: show, assignable: dana)).to be(false)
  end

  it "decides for several at once, adding labels without taking any away" do
    ari = create(:person, name: "Ari Lind").tap { |p| org.people << p }
    create(:audition_request, audition_cycle: cycle, requestable: ari)
    CastingLabels.new(org).set!(ari, does: [ "Magic" ])

    patch manage_audition_decide_several_path(cycle), params: { person_ids: [ dana.id, ari.id ], does: [ "Host" ], pool_ids: [ shared.id ] }

    expect(AuditionDecision.where(audition_cycle: cycle).count).to eq(2)
    expect(CastingLabels.new(org).names_by_person([ ari.id ], CastingLabel::DOES)[ari.id]).to contain_exactly("Magic", "Host")
    expect(shared.reload.people).to include(dana, ari)
  end

  it "notifies each person once with all their news, marks the cast page notified, and asks again only when the news changes" do
    patch manage_audition_person_decide_path(cycle, dana), params: { pool_ids: [ pool.id ], casts: [ "#{show.id}:#{fan_dancer.id}" ] }

    get manage_audition_path(cycle)
    window = page.at_css("#audition-notify")
    expect(window.css("[data-notify-group]").map { |g| g["data-notify-group"] }).to eq(%w[pools cast])
    expect(page.at_css("[data-notify-bar]").text).to include("1 person has news waiting.")

    expect {
      post manage_audition_notify_path(cycle), params: { keys: [ "pools:#{dana.id}", "cast:#{dana.id}" ] }
    }.to change { Notification.where(user: dana.user).count }.by(1)

    note = Notification.where(user: dana.user).last
    expect(note.title).to include("news about your audition")
    expect(note.body).to include("Comic-Tease!’s talent pool", "as Fan dancer")
    expect(AuditionDecision.find_by!(person: dana).notified_at).to be_present
    expect(ShowCastNotification.find_by(show: show, assignable: dana, role: fan_dancer)&.notified_at).to be_present

    get manage_audition_path(cycle)
    expect(page.at_css("#audition-notify")).to be_nil

    patch manage_audition_person_decide_path(cycle, dana), params: { pool_ids: [ pool.id, shared.id ], casts: [ "#{show.id}:#{fan_dancer.id}" ] }
    expect(AuditionDecision.find_by!(person: dana).notified_at).to be_nil
  end

  it "sends nobody who was unticked, and uses the words changed for this sending" do
    patch manage_audition_person_decide_path(cycle, dana), params: { not_this_time: "1" }

    post manage_audition_notify_path(cycle), params: { keys: [], texts: { not_this_time: "Thank you." } }
    expect(Notification.where(user: dana.user)).to be_empty

    post manage_audition_notify_path(cycle), params: { keys: [ "not_this_time:#{dana.id}" ], texts: { not_this_time: "Thanks for coming in, {{recipient_name}}." } }
    expect(Notification.where(user: dana.user).last.body).to include("Thanks for coming in, Dana.")
  end

  it "lets a reviewer read and vote but not decide" do
    reviewer = create(:user, password: password)
    create(:organization_role, user: reviewer, organization: org)
    post handle_signin_path, params: { email_address: reviewer.email_address, password: password }

    get manage_audition_path(cycle, person: dana.id)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("[data-card-decide]")).to be_nil

    patch manage_audition_person_decide_path(cycle, dana), params: { not_this_time: "1" }
    expect(AuditionDecision.count).to eq(0)
  end
end
