# frozen_string_literal: true

require "rails_helper"

# Several acts one performer gave up, sent out together (Tim, 2026-12-12).
# The vacancy page lists every act and asks whether different people may take
# different acts (the default) or one person takes all of them; each person
# invited gets one invitation for every open act; the claim page follows that
# choice. On a show cast by acts, someone already in the lineup can be picked
# by name to cover an act, while "everyone" still leaves the lineup out.
RSpec.describe "Sending out several acts together", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:owner_person) { create(:person, user: owner, name: "Olive Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:production) { create(:production, organization: org, name: "The Velvet Hour", casting_mode: "act_based") }

  # Lineup: Fan Dance, Juggling, an intermission, Aerial Hoop, Finale: acts 1 to 4.
  let!(:lineup) do
    [ [ "Fan Dance", nil ], [ "Juggling", nil ], [ "Intermission", "break" ], [ "Aerial Hoop", nil ], [ "Finale", nil ] ].each_with_index.map do |(name, category), index|
      create(:role, { production: production, name: name, position: index }.merge(category ? { category: category } : {}))
    end
  end
  let!(:show) { create(:show, production: production, date_and_time: 3.weeks.from_now) }

  let(:juniper) { create(:person, name: "Juniper Vale").tap { |p| org.people << p } }
  let(:jo) { create(:person, name: "Jo Lineup").tap { |p| org.people << p } }
  let(:bea_user) { create(:user, password: password) }
  let(:bea) { create(:person, user: bea_user, name: "Bea Cover").tap { |p| org.people << p; bea_user.update!(default_person: p) } }
  let(:cal) { create(:person, name: "Cal Cover").tap { |p| org.people << p } }

  def act(name) = show.available_roles.find_by!(name: name)
  def page = Nokogiri::HTML(response.body)
  def text = page.text.squish
  def vacancy(name) = RoleVacancy.find_by!(show: show, role: act(name))
  def invitation(person, name) = RoleVacancyInvitation.find_by!(person: person, role_vacancy: vacancy(name))
  def holder(name) = show.show_person_role_assignments.find_by(role: act(name))&.assignable

  before do
    create(:show_person_role_assignment, show: show, role: act("Fan Dance"), assignable: juniper)
    create(:show_person_role_assignment, show: show, role: act("Finale"), assignable: juniper)
    create(:show_person_role_assignment, show: show, role: act("Juggling"), assignable: jo)
    [ jo, bea, cal ].each { |p| create(:talent_pool_membership, talent_pool: production.talent_pool, member: p) }

    # Juniper can't make either act.
    keys = [ act("Fan Dance"), act("Finale") ].map { |role| "#{role.id}:Person:#{juniper.id}" }
    post vacancy_confirm_path(show, token: VacancyController.generate_token(juniper)), params: { role_ids: keys }
    clear_enqueued_jobs

    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def send_out(together: false, **params)
    post manage_send_invitations_casting_vacancy_path(production, vacancy("Fan Dance")),
         params: { taken_together: together ? "1" : "0", invite_mode: "all" }.merge(params)
  end

  describe "the vacancy page" do
    it "lists both acts and asks who can take them, with different people chosen to start" do
      get manage_casting_vacancy_path(production, vacancy("Finale"))

      expect(response).to have_http_status(:ok)
      expect(page.css("[data-vacancy-act]").map { |row| row.text.squish }).to eq([ "Act 1 · Fan Dance Open", "Act 4 · Finale Open" ])
      choice = page.at_css("[data-vacancy-taken-together]")
      expect(choice.text.squish).to include("Who can take these 2 acts?", "Different people can take different acts", "One person takes both")
      expect(choice.at_css("input[value='0']")["checked"]).to be_present
      expect(choice.at_css("input[value='1']")["checked"]).to be_nil
    end

    it "asks nothing for one act" do
      vacancy("Finale").cancel!

      get manage_casting_vacancy_path(production, vacancy("Fan Dance"))

      expect(page.at_css("[data-vacancy-taken-together]")).to be_nil
      expect(page.css("[data-vacancy-act]")).to be_empty
    end
  end

  describe "sending invitations" do
    it "invites everyone outside the lineup to both acts, with one email each" do
      expect { send_out }.to change(RoleVacancyInvitation, :count).by(4)

      expect(RoleVacancyInvitation.where(role_vacancy: vacancy("Fan Dance")).pluck(:person_id)).to contain_exactly(bea.id, cal.id)
      expect(RoleVacancyInvitation.where(role_vacancy: vacancy("Finale")).pluck(:person_id)).to contain_exactly(bea.id, cal.id)
      expect([ vacancy("Fan Dance"), vacancy("Finale") ]).to all(have_attributes(taken_together: false, status: "finding_replacement"))

      perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)
      mails = ActionMailer::Base.deliveries.select { |mail| mail.subject.include?("Replacement needed") }
      expect(mails.flat_map(&:to)).to contain_exactly(bea.email, cal.email)
      body = ActionController::Base.helpers.strip_tags(mails.first.html_part&.body&.to_s || mails.first.body.to_s).squish
      expect(mails.first.subject).to eq("Replacement needed for 2 acts in The Velvet Hour")
      expect(body).to include("Act 1 · Fan Dance and Act 4 · Finale", "They can go to different people, so you can claim all of them or only the ones you can do.")
    end

    it "keeps one person for both, and says so in the invitation" do
      send_out(together: true)

      expect([ vacancy("Fan Dance"), vacancy("Finale") ]).to all(have_attributes(taken_together: true))
      perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)
      mail = ActionMailer::Base.deliveries.find { |m| m.to.include?(bea.email) }
      expect(ActionController::Base.helpers.strip_tags(mail.html_part&.body&.to_s || mail.body.to_s).squish)
        .to include("They go to one person, so whoever claims them performs all of them.")

      get manage_casting_vacancy_path(production, vacancy("Fan Dance"))
      expect(page.at_css("[data-vacancy-taken-together] input[value='1']")["checked"]).to be_present
    end

    it "invites someone already in the lineup when they're picked by name" do
      send_out(invite_mode: "specific", member_ids: [ "Person_#{jo.id}" ])

      expect(RoleVacancyInvitation.where(person: jo).count).to eq(2)
    end

    it "invites someone invited to one act to the other only" do
      vacancy("Finale").invitations.create!(person: cal)

      send_out(invite_mode: "specific", member_ids: [ "Person_#{cal.id}" ])

      expect(RoleVacancyInvitation.where(person: cal).map { |inv| inv.role_vacancy.role.name }).to contain_exactly("Fan Dance", "Finale")
    end

    it "names the acts someone in the lineup already does when picking" do
      get manage_people_picker_search_path, params: { scope: "members", list: "pool", production_id: production.id, show_id: show.id, in_show: "badge" }

      expect(response.body).to include("Already doing Act 2")
    end

    it "lists one card per person, saying which act they claimed" do
      send_out
      RoleVacancy.claim_several!(bea, [ vacancy("Finale") ])

      get manage_casting_vacancy_path(production, vacancy("Fan Dance"))

      expect(page.at_css("[data-invitation-card='#{bea.id}']").text.squish).to include("Bea Cover", "Claimed Act 4")
      expect(page.css("[data-vacancy-act]").map { |row| row.text.squish }).to eq([ "Act 1 · Fan Dance Invitations sent", "Act 4 · Finale Taken by Bea Cover" ])
    end
  end

  describe "claiming, when different people may take different acts" do
    before { send_out }

    it "offers both acts, each ticked to start" do
      get claim_vacancy_path(invitation(bea, "Fan Dance").token)

      boxes = page.css("[data-claim-choose] input[type=checkbox]")
      expect(boxes.map { |box| box["value"].to_i }).to eq([ vacancy("Fan Dance").id, vacancy("Finale").id ])
      expect(boxes).to all(satisfy { |box| box["checked"].present? })
      expect(text).to include("Which acts can you take?", "Claim these 2 acts")
    end

    it "claims only the act ticked and leaves the other open" do
      post do_claim_vacancy_path(invitation(bea, "Fan Dance").token), params: { vacancy_ids: [ vacancy("Finale").id ] }

      expect(response).to redirect_to(claim_vacancy_success_path(invitation(bea, "Fan Dance").token, vacancy_ids: vacancy("Finale").id.to_s))
      expect(holder("Finale")).to eq(bea)
      expect(holder("Fan Dance")).to be_nil
      expect(vacancy("Fan Dance")).to be_finding_replacement
      expect(invitation(cal, "Fan Dance").can_claim?).to be(true)
    end

    it "claims both, with one notice to the production team" do
      ProductionNotificationSetting.create!(production: production, user: owner, enabled: true)

      post do_claim_vacancy_path(invitation(bea, "Fan Dance").token), params: { vacancy_ids: [ vacancy("Fan Dance").id, vacancy("Finale").id ] }

      expect([ holder("Fan Dance"), holder("Finale") ]).to eq([ bea, bea ])
      expect { perform_enqueued_jobs(only: VacancyNotificationJob) }.to change { Notification.where(user: owner).count }.by(1)
      notice = Notification.where(user: owner).last
      expect(notice.kind).to eq("vacancy_filled_several")
      expect(ActionController::Base.helpers.strip_tags(notice.body).squish)
        .to include("Bea Cover has claimed 2 acts that Juniper Vale can't make", "Act 1 · Fan Dance and Act 4 · Finale")

      follow_redirect!
      expect(text).to include("You've successfully claimed Act 1 · Fan Dance and Act 4 · Finale.")
    end

    it "opens the act still open when the link's own act was taken" do
      RoleVacancy.claim_several!(cal, [ vacancy("Fan Dance") ])

      get claim_vacancy_path(invitation(bea, "Fan Dance").token)

      expect(response).to redirect_to(claim_vacancy_path(invitation(bea, "Finale").token))
      follow_redirect!
      expect(text).to include("You're Invited!", "Finale")
    end

    it "declines both at once" do
      post decline_claim_vacancy_path(invitation(bea, "Fan Dance").token)

      expect([ invitation(bea, "Fan Dance"), invitation(bea, "Finale") ]).to all(be_declined)
    end

    it "shows the person one invitation for both acts on their own page" do
      post handle_signin_path, params: { email_address: bea_user.email_address, password: password }

      get my_dashboard_path

      expect(text.scan("You're invited to cover 2 acts").size).to eq(1)
      expect(text).to include("Act 1 · Fan Dance and Act 4 · Finale", "You can claim any of them.")
    end
  end

  describe "claiming, when one person takes both" do
    before { send_out(together: true) }

    it "says they go to one person" do
      get claim_vacancy_path(invitation(bea, "Finale").token)

      expect(page.at_css("[data-claim-together]").text.squish).to include("2 acts for one person", "These acts go to one person. If you claim them, you're taking on both.",
                                                                          "Act 1 · Fan Dance", "Act 4 · Finale")
      expect(page.css("input[type=checkbox]")).to be_empty
      expect(text).to include("Claim both acts")
    end

    it "claims both even when only one is sent" do
      post do_claim_vacancy_path(invitation(bea, "Finale").token), params: { vacancy_ids: [ vacancy("Finale").id ] }

      expect([ holder("Fan Dance"), holder("Finale") ]).to eq([ bea, bea ])
      expect(invitation(cal, "Fan Dance")).not_to be_can_claim
    end

    it "claims none when one of them was taken in the meantime" do
      vacancy("Fan Dance").fill!(cal)

      expect(RoleVacancy.claim_several!(bea, [ vacancy("Fan Dance"), vacancy("Finale") ])).to be(false)
      expect(holder("Finale")).to be_nil
    end
  end
end
