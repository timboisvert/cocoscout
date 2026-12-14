# frozen_string_literal: true

require "rails_helper"

# Leaving an organization, from Account → Organizations: everything that ties
# the person to that organization's productions goes, and nothing of theirs
# with another organization does. It is one transaction, so a failure leaves
# the person where they were.
RSpec.describe "Leaving an organization", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password, email_address: "lena@example.com") }
  let!(:person) { create(:person, user: user, name: "Lena Performer").tap { |p| user.update!(default_person: p) } }
  let(:someone_else) { create(:person, name: "Otto Other") }

  let(:organization) { create(:organization, name: "Left Theater") }
  let(:production) { create(:production, organization: organization) }
  let(:show) { create(:show, production: production) }
  let(:role) { create(:role, production: production) }

  let(:other_organization) { create(:organization, name: "Kept Theater") }
  let(:other_production) { create(:production, organization: other_organization) }
  let(:other_show) { create(:show, production: other_production) }
  let(:other_role) { create(:role, production: other_production) }

  before do
    [ production, other_production ].each do |a_production|
      create(:talent_pool_membership, talent_pool: a_production.talent_pool, member: person)
    end
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def leave
    delete leave_organization_account_path(organization)
  end

  it "removes the person's vacancy invitations for that organization's productions and nothing else" do
    theirs = create(:role_vacancy_invitation, person: person, role_vacancy: create(:role_vacancy, show: show, role: role))
    elsewhere = create(:role_vacancy_invitation, person: person, role_vacancy: create(:role_vacancy, show: other_show, role: other_role))
    another_persons = create(:role_vacancy_invitation, person: someone_else, role_vacancy: theirs.role_vacancy)

    leave

    expect(response).to redirect_to(account_organizations_path)
    expect(flash[:notice]).to eq("You have been removed from Left Theater.")
    expect(RoleVacancyInvitation.exists?(theirs.id)).to be(false)
    expect(RoleVacancyInvitation.exists?(elsewhere.id)).to be(true)
    expect(RoleVacancyInvitation.exists?(another_persons.id)).to be(true)
    expect(RoleVacancy.exists?(theirs.role_vacancy_id)).to be(true)
  end

  # A vacancy names every date it covers (role_vacancy_shows, for linked
  # dates). An invitation goes when any of those dates is the organization's,
  # whichever date the vacancy itself hangs on.
  it "removes an invitation for a vacancy that covers one of the organization's dates" do
    vacancy = create(:role_vacancy, show: other_show, role: other_role)
    vacancy.role_vacancy_shows.create!(show: show)
    covering = create(:role_vacancy_invitation, person: person, role_vacancy: vacancy)

    leave

    expect(RoleVacancyInvitation.exists?(covering.id)).to be(false)
  end

  it "removes the person from the organization's productions and leaves the other organization's alone" do
    cycle = create(:audition_cycle, production: production)
    other_cycle = create(:audition_cycle, production: other_production)
    gone = [
      create(:show_person_role_assignment, show: show, role: role, assignable: person),
      create(:audition_request, audition_cycle: cycle, requestable: person),
      CastAssignmentStage.create!(audition_cycle: cycle, talent_pool: production.talent_pool, assignable: person),
      create(:role_eligibility, role: role, member: person),
      create(:show_availability, show: show, available_entity: person)
    ]
    kept = [
      create(:show_person_role_assignment, show: other_show, role: other_role, assignable: person),
      create(:audition_request, audition_cycle: other_cycle, requestable: person),
      CastAssignmentStage.create!(audition_cycle: other_cycle, talent_pool: other_production.talent_pool, assignable: person),
      create(:role_eligibility, role: other_role, member: person),
      create(:show_availability, show: other_show, available_entity: person),
      create(:show_person_role_assignment, show: show, role: role, assignable: someone_else),
      create(:audition_request, audition_cycle: cycle, requestable: someone_else)
    ]

    leave

    expect(response).to redirect_to(account_organizations_path)
    expect(gone.select { |record| record.class.exists?(record.id) }).to be_empty
    expect(kept.reject { |record| record.class.exists?(record.id) }).to be_empty
    expect(TalentPoolMembership.where(member: person).map(&:talent_pool)).to eq([ other_production.talent_pool ])
  end

  # A show that has happened keeps who was in it, and their attendance.
  it "keeps the person's and their group's assignments and attendance for shows that have happened" do
    group = create(:group)
    create(:group_membership, group: group, person: person)
    past_show = create(:show, production: production, date_and_time: 2.weeks.ago)
    earlier_tonight = create(:show, production: production, date_and_time: 1.hour.ago)
    kept = [ past_show, earlier_tonight ].flat_map do |a_show|
      [ create(:show_person_role_assignment, show: a_show, role: role, assignable: person),
        create(:show_person_role_assignment, show: a_show, role: role, assignable: group) ]
    end
    attendance = ShowAttendanceRecord.create!(show: past_show, show_person_role_assignment: kept.first, status: "present")
    upcoming = [ create(:show_person_role_assignment, show: show, role: role, assignable: person),
                 create(:show_person_role_assignment, show: show, role: role, assignable: group) ]

    leave

    expect(response).to redirect_to(account_organizations_path)
    expect(kept.reject { |record| record.class.exists?(record.id) }).to be_empty
    expect(ShowAttendanceRecord.exists?(attendance.id)).to be(true)
    expect(upcoming.select { |record| record.class.exists?(record.id) }).to be_empty
  end

  it "takes the person's groups out too" do
    group = create(:group)
    create(:group_membership, group: group, person: person)
    create(:talent_pool_membership, talent_pool: production.talent_pool, member: group)
    cycle = create(:audition_cycle, production: production)
    gone = [
      create(:show_person_role_assignment, show: show, role: role, assignable: group),
      create(:audition_request, audition_cycle: cycle, requestable: group),
      create(:role_eligibility, role: role, member: group),
      create(:show_availability, show: show, available_entity: group)
    ]

    leave

    expect(response).to redirect_to(account_organizations_path)
    expect(gone.select { |record| record.class.exists?(record.id) }).to be_empty
    expect(TalentPoolMembership.where(member: group)).to be_empty
  end
end
