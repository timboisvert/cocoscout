# frozen_string_literal: true

require "rails_helper"

# Finding a replacement (1.5.2, step 4): choose what can take the spot, read
# what the invitation says, and invite people, available first. An act can be
# replaced by another kind of act, and takes its name on that date only.
RSpec.describe "Finding a replacement", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Bright Star Circus", casting_mode: "act_based") }
  let(:labels) do
    CastingLabel.start_list!(org, CastingLabel::DOES)
    org.casting_labels.create!(kind: CastingLabel::DOES, name: "Juggling")
    CastingLabel.named(org, CastingLabel::DOES, %w[Clown Juggling Magic]).index_by(&:name)
  end
  let!(:clown) { create(:role, production: production, name: "Clown", position: 0).tap { |role| role.set_fill(RoleFill::DOES, label_ids: [ labels["Clown"].id ], person_ids: []); role.save! } }
  let!(:magic) { create(:role, production: production, name: "Magic", position: 1).tap { |role| role.set_fill(RoleFill::DOES, label_ids: [ labels["Magic"].id ], person_ids: []); role.save! } }
  let!(:show) { create(:show, production: production, date_and_time: 3.weeks.from_now) }
  let(:other_show) { create(:show, production: production, date_and_time: 5.weeks.from_now) }

  def someone(name, *does)
    create(:person, name: name).tap do |person|
      org.people << person
      production.talent_pool.talent_pool_memberships.create!(member: person)
      CastingLabels.new(org).set!(person, does: does, good_for: [])
    end
  end

  let!(:june) { someone("June Okafor", "Clown") }
  let!(:sol) { someone("Sol Adeyemi", "Clown") }
  let!(:felix) { someone("Felix Grant", "Juggling") }
  let!(:theo) { someone("Theo Lindqvist", "Magic") }
  let!(:nell) { someone("Nell Plain") }
  let!(:vacancy) do
    create(:role_vacancy, show: show, role: act("Clown"), vacated_by: june)
  end

  # A date cast by acts has a running order of its own from the start
  def act(name) = show.available_roles.find_by!(name: name)
  def page = Nokogiri::HTML(response.body)
  def listed = page.css("[data-vacancy-invitees] li").map { |row| row.text.squish }
  def names = page.css("[data-vacancy-invitees] li .truncate.font-medium").map { |name| name.text.squish }

  before do
    create(:show_availability, :available, show: show, available_entity: felix)
    create(:show_availability, :unavailable, show: show, available_entity: theo)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  it "offers any act first, the act's own kind, and something else" do
    get manage_casting_vacancy_path(production, vacancy)
    expect(response).to have_http_status(:ok)
    text = page.text.squish
    expect(text).to include("Replace June Okafor", "What can take this spot?", "June was Act 1 · Clown.",
                            "Any act", "Clown or Magic. 2 people", "Only Clown", "1 person", "Something else", "What they’ll read", "Who to invite")
    expect(page.at_css("input[name='take'][value='any']")["checked"]).to be_present
    expect(page.css("select[name='take_label_id'] option").map(&:text)).to include("Juggling")
    # Available first, the one who dropped out never, and nobody chosen yet
    expect(listed.size).to eq(2)
    expect(listed.first).to include("Sol Adeyemi", "Clown", "Never cast", "No answer")
    expect(listed.last).to include("Theo Lindqvist", "Unavailable")
    expect(page.css("input[name='member_ids[]'][checked]")).to be_empty
    expect(page.css("input[name='member_ids[]']").map { |box| box["class"] }).to all(include("accent-pink-500"))
    expect(response.body).not_to include("turbo_confirm")
  end

  it "lists the people for another choice, and everyone when asked" do
    get manage_people_casting_vacancy_path(production, vacancy), params: { take: "does", take_label_id: labels["Juggling"].id }
    expect(listed.size).to eq(1)
    expect(listed.first).to include("Felix Grant", "Juggling", "Available")
    expect(page.at_css("input[name='member_ids[]']")["data-kind"]).to eq("Juggling")
    expect(page.text.squish).to include("1 of the 1 is available.", "Select all 1")

    get manage_people_casting_vacancy_path(production, vacancy), params: { take: "same" }
    expect(names).to eq([ "Sol Adeyemi" ])

    get manage_people_casting_vacancy_path(production, vacancy), params: { take: "any", everyone: "1" }
    expect(names).to eq([ "Felix Grant", "Nell Plain", "Sol Adeyemi", "Theo Lindqvist" ])
    expect(response.body).not_to include("Show everyone this production casts from")
  end

  it "invites for another kind of act, and the act takes it on this date only" do
    VacancyTemplates.ensure!
    perform_enqueued_jobs do
      post manage_send_invitations_casting_vacancy_path(production, vacancy),
           params: { take: "does", take_label_id: labels["Juggling"].id, member_ids: [ "Person_#{felix.id}" ] }
    end
    expect(response).to redirect_to(manage_casting_vacancy_path(production, vacancy))
    expect(vacancy.reload).to have_attributes(take_rule: "does", take_label_ids: [ labels["Juggling"].id ], status: "finding_replacement")
    invitation = vacancy.invitations.find_by!(person: felix)
    expect(invitation.email_subject).to start_with("A spot is open in Bright Star Circus on ")
    expect(invitation.email_body).to include("We are looking for <strong>Juggling</strong>", "The first person to accept gets it.")
    expect(invitation.email_body).not_to include("Clown", "{{spot")

    get manage_casting_vacancy_path(production, vacancy)
    expect(page.at_css("[data-invitation-card='#{felix.id}']").text.squish).to include("Felix Grant", "No answer yet")
    expect(response.body).to include(manage_resend_casting_vacancy_invitation_path(production, vacancy, invitation))
    post manage_resend_casting_vacancy_invitation_path(production, vacancy, invitation)
    expect(response).to redirect_to(manage_casting_vacancy_path(production, vacancy))

    # The performer reads what is wanted, not what dropped out
    get claim_vacancy_path(invitation.token)
    expect(page.text.squish).to include("The spot Juggling")
    expect(page.text.squish).not_to include("Clown")

    expect(invitation.claim!).to be_truthy
    spot = show.show_person_role_assignments.find_by!(assignable: felix).role
    expect(spot).to have_attributes(name: "Juggling", show_id: show.id, fill_label_ids: [ labels["Juggling"].id ])
    expect(vacancy.reload).to have_attributes(status: "filled", role_id: spot.id, filled_by: felix)
    expect(show.available_roles.map(&:name)).to eq(%w[Juggling Magic])
    # The production's own order, and every other date, still has the clown
    expect(clown.reload.name).to eq("Clown")
    expect(other_show.available_roles.map(&:name)).to eq(%w[Clown Magic])

    get manage_casting_vacancy_path(production, vacancy)
    expect(page.text.squish).to include("Felix Grant took this spot")
  end

  it "keeps the act as it is for the same kind, and says so in the usual invitation" do
    post manage_send_invitations_casting_vacancy_path(production, vacancy), params: { take: "same", member_ids: [ "Person_#{sol.id}" ] }
    expect(vacancy.reload.take_rule).to eq("same")
    vacancy.invitations.find_by!(person: sol).claim!
    expect(show.show_person_role_assignments.find_by!(assignable: sol).role).to have_attributes(name: "Clown", show_id: show.id)
  end

  it "takes any act: a clown keeps the act a clown, a magician makes a second magic act" do
    post manage_send_invitations_casting_vacancy_path(production, vacancy), params: { take: "any", member_ids: [ "Person_#{sol.id}", "Person_#{theo.id}" ] }
    expect(vacancy.reload.take_rule).to eq("any")
    expect(Replacement.new(vacancy).kind_for(sol)).to be_nil
    vacancy.invitations.find_by!(person: theo).claim!
    expect(show.reload.available_roles.map(&:name)).to eq([ "Magic 2", "Magic" ])
  end

  it "needs something chosen under Something else, and somebody to invite" do
    post manage_send_invitations_casting_vacancy_path(production, vacancy), params: { take: "does", take_label_id: "", member_ids: [ "Person_#{felix.id}" ] }
    expect(flash[:alert]).to eq("Choose what they do.")
    post manage_send_invitations_casting_vacancy_path(production, vacancy), params: { take: "any" }
    expect(flash[:alert]).to be_present
    expect(vacancy.invitations).to be_empty
  end

  it "puts the person back or closes the spot from the menu" do
    get manage_casting_vacancy_path(production, vacancy)
    expect(response.body).to include("Put June back", "Close without a replacement", manage_reclaim_casting_vacancy_path(production, vacancy), manage_cancel_casting_vacancy_path(production, vacancy))
    post manage_cancel_casting_vacancy_path(production, vacancy)
    get manage_casting_vacancy_path(production, vacancy)
    expect(page.text.squish).to include("Closed without a replacement")
    expect(page.css("input[name='member_ids[]']")).to be_empty
  end

  it "offers a role its own list or anyone, and never renames a role" do
    plain = create(:production, organization: org, name: "Red Velvet Comedy")
    host = create(:role, production: plain, name: "Host")
    night = create(:show, production: plain, date_and_time: 2.weeks.from_now)
    plain.talent_pool.talent_pool_memberships.create!(member: felix)
    open = create(:role_vacancy, show: night, role: host, vacated_by: june)
    get manage_casting_vacancy_path(plain, open)
    text = page.text.squish
    expect(text).to include("Anyone this production casts from", "Something else")
    expect(text).not_to include("Any act", "Only ")
    expect(page.at_css("input[name='member_ids[]']")["data-kind"]).to be_nil
  end
end
