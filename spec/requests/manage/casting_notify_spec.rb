# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Manage::Casting per-individual notify", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org) }
  let!(:roles) { create_list(:role, 5, production: production) }
  let(:show) { create(:show, production: production) }

  # Cast 4 of the 5 roles (show stays NOT fully cast).
  let!(:cast) do
    roles.first(4).map do |role|
      person = create(:person)
      create(:show_person_role_assignment, show: show, role: role, assignable: person)
      person
    end
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def visible_keys
    show.show_person_role_assignments.visible_to_performers.pluck(:assignable_type, :assignable_id).to_set
  end

  describe "POST notify (partial, no finalize)" do
    it "notifies only the selected members and does not finalize the show" do
      expect(show.fully_cast?).to be(false)

      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: [ "Person:#{cast[0].id}", "Person:#{cast[1].id}" ],
        cast_email_draft: { title: "You're in!", body: "Congrats" }
      }
      expect(response).to redirect_to(manage_casting_show_cast_path(production, show))

      show.reload
      expect(show.casting_finalized?).to be(false)

      # Selected two are now visible to performers; the other two are not.
      expect(visible_keys).to include([ "Person", cast[0].id ], [ "Person", cast[1].id ])
      expect(visible_keys).not_to include([ "Person", cast[2].id ], [ "Person", cast[3].id ])

      # Exactly two cast notifications recorded.
      expect(show.show_cast_notifications.cast_notifications.count).to eq(2)
    end

    it "rejects when nothing is selected" do
      post manage_casting_show_notify_path(production, show), params: { assignable_keys: [] }
      expect(show.reload.show_cast_notifications).to be_empty
    end
  end

  describe "removing an already-notified person" do
    it "clears their notification (and hides them) when a removal notice is sent" do
      # Notify person 0, then remove them from the cast.
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: [ "Person:#{cast[0].id}" ], cast_email_draft: { title: "Hi", body: "x" }
      }
      expect(show.show_cast_notifications.cast_notifications.where(assignable: cast[0]).count).to eq(1)

      show.show_person_role_assignments.find_by(assignable: cast[0]).destroy!

      post manage_casting_show_notify_path(production, show), params: {
        removed_keys: [ "Person:#{cast[0].id}" ], removed_email_draft: { title: "Update", body: "y" }
      }

      expect(show.show_cast_notifications.cast_notifications.where(assignable: cast[0])).to be_empty
    end
  end

  describe "POST finalize (whole show) still works once fully cast" do
  end

  describe "auto-lock: notifying the last member finalizes the show" do
    let!(:fifth) { create(:person).tap { |p| create(:show_person_role_assignment, show: show, role: roles.last, assignable: p) } }

    it "does NOT lock while someone is still unnotified" do
      keys = (cast.first(4)).map { |p| "Person:#{p.id}" }
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: keys, cast_email_draft: { title: "Hi", body: "x" }
      }
      expect(show.reload.casting_finalized?).to be(false) # fifth still unnotified
    end

    it "locks once the final member is notified" do
      all_keys = (cast + [ fifth ]).map { |p| "Person:#{p.id}" }
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: all_keys, cast_email_draft: { title: "Hi", body: "x" }
      }
      expect(show.reload.casting_finalized?).to be(true)
    end

    it "ignores guests when deciding 'everyone notified'" do
      # Replace the 5th assignment with a guest; notifying the 4 people should lock.
      show.show_person_role_assignments.find_by(assignable: fifth).destroy!
      show.show_person_role_assignments.create!(role: roles.last, guest_name: "Guest Star")
      expect(show.reload.fully_cast?).to be(true)

      keys = cast.map { |p| "Person:#{p.id}" }
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: keys, cast_email_draft: { title: "Hi", body: "x" }
      }
      expect(show.reload.casting_finalized?).to be(true)
    end
  end

  describe "casting index shows notification status per show" do
    it "shows how many are not notified even when fully cast" do
      # Fully cast the show (fill the 5th role), notify only 2 of the 5.
      fifth = create(:person)
      create(:show_person_role_assignment, show: show, role: roles.last, assignable: fifth)
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: [ "Person:#{cast[0].id}", "Person:#{cast[1].id}" ], cast_email_draft: { title: "Hi", body: "x" }
      }
      expect(show.reload.casting_finalized?).to be(false)

      get manage_casting_production_path(production)
      expect(response).to have_http_status(:ok)
      row = Nokogiri::HTML(response.body).at_css("[data-front-row='#{show.id}']")
      expect(row["data-state"]).to eq("notify")
      expect(row.text).to include("3 not notified")
      expect(row.at_css("[data-menu-alert]")).to be_present
    end

    it "has nothing to notify once everyone cast has been notified" do
      keys = cast.map { |p| "Person:#{p.id}" }
      # Only 4 of 5 roles cast; notify all 4 -> partially cast but all-notified.
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: keys, cast_email_draft: { title: "Hi", body: "x" }
      }
      get manage_casting_production_path(production)
      row = Nokogiri::HTML(response.body).at_css("[data-front-row='#{show.id}']")
      expect(row.text).to include("4 of 5 cast")
      expect(row.at_css("[data-menu-alert]")).to be_nil
    end
  end

  describe "payment-setup nudge in cast messages" do
    before { PaymentTemplateUpdater.ensure_nudge! } # seed the nudge template

    def cast_only(person)
      show.show_person_role_assignments.where(role: roles.first).destroy_all
      create(:show_person_role_assignment, show: show, role: roles.first, assignable: person)
      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: [ "Person:#{person.id}" ], cast_email_draft: { title: "Cast", body: "You're in!" }
      }
      Message.order(:created_at).last
    end

    it "appends the nudge for a cast member who hasn't connected a bank" do
      person = create(:person, user: create(:user))
      msg = cast_only(person)
      expect(msg.body.to_plain_text).to include("set up your payment details")
    end

    it "omits the nudge for a cast member who can already receive payouts" do
      person = create(:person, user: create(:user), stripe_account_id: "acct_x", payouts_enabled: true)
      msg = cast_only(person)
      expect(msg.body.to_plain_text).not_to include("set up your payment details")
    end
  end

  describe "message interpolation" do
    it "delivers a message with placeholders replaced (no literal {{...}})" do
      recipient = create(:user)
      person = create(:person, user: recipient)
      role = roles.first
      show.show_person_role_assignments.where(role: role).destroy_all
      create(:show_person_role_assignment, show: show, role: role, assignable: person)

      post manage_casting_show_notify_path(production, show), params: {
        assignable_keys: [ "Person:#{person.id}" ],
        cast_email_draft: { title: "Cast in {{production_name}}", body: "<div>Role: {{role_name}} for {{production_name}}</div>" }
      }

      msg = Message.order(:created_at).last
      expect(msg).to be_present
      expect(msg.subject).to include(production.name)
      expect(msg.subject).not_to include("{{")
      expect(msg.body.to_plain_text).to include(production.name)
      expect(msg.body.to_plain_text).not_to include("{{")
    end
  end

  describe "a linked show's untouched words" do
    # The modal writes the subject for the show and its linked shows
    # ("November 25 & November 28"); sent as it came, the notice is a
    # Notification and never a Message as well (Tim, 2026-11-24).
    it "sends a notification and no message" do
      ContentTemplate.find_by!(key: "cast_notification").update!(subject: "Cast Confirmation: {{show_dates}}")
      linkage = EventLinkage.create!(production: production)
      show.update!(event_linkage: linkage)
      other = create(:show, production: production, event_linkage: linkage, date_and_time: show.date_and_time + 3.days)
      person = create(:person, user: create(:user))
      show.show_person_role_assignments.where(role: roles.first).destroy_all
      create(:show_person_role_assignment, show: show, role: roles.first, assignable: person)

      dates = [ show, other ].map { |s| s.date_and_time.strftime("%B %-d") }.join(" & ")

      expect {
        post manage_casting_show_notify_path(production, show), params: {
          assignable_keys: [ "Person:#{person.id}" ],
          cast_email_draft: { title: "Cast Confirmation: #{dates}", body: "You're cast" }
        }
      }.to change { Notification.where(user: person.user, kind: "cast_notification").count }.by(1)
        .and change(Message, :count).by(0)
    end
  end

  describe "notification state follows adds and removals on a running order" do
    before { org.update!(comped_indefinitely: true) } # second production

    let(:act_production) { create(:production, organization: org, casting_mode: "act_based") }
    let!(:magic)  { create(:role, production: act_production, name: "Magic", position: 0) }
    let!(:aerial) { create(:role, production: act_production, name: "Aerial", position: 1) }
    let(:act_show) { create(:show, production: act_production) }
    let(:performer) { create(:person, name: "Trixie Tassels", user: create(:user)).tap { |p| org.people << p } }

    def notify!(person)
      post manage_casting_show_notify_path(act_production, act_show), params: {
        assignable_keys: [ "Person:#{person.id}" ],
        cast_email_draft: { title: "You're in", body: "<div>x</div>" }
      }
    end

    it "offers a removal notice after their act is cut, and sends it without the role" do
      magic_copy = act_show.custom_roles.find_by(name: "Magic")
      create(:show_person_role_assignment, show: act_show, role: magic_copy, assignable: performer)
      notify!(performer)
      expect(act_show.reload.removed_cast_members).to be_empty

      delete manage_destroy_casting_show_role_path(act_production, act_show, magic_copy)

      # The notification record outlives the act — a removal notice is owed
      expect(act_show.reload.removed_cast_members.map(&:id)).to eq([ performer.id ])

      post manage_casting_show_notify_path(act_production, act_show), params: {
        removed_keys: [ "Person:#{performer.id}" ],
        removed_email_draft: { title: "Change", body: "<div>Released: {{role_names}}</div>" }
      }
      msg = Message.order(:created_at).last
      expect(msg.body.to_plain_text).to include("Released: your spot in this show")
      expect(act_show.reload.removed_cast_members).to be_empty
    end

    it "flags a notified performer's NEW act as unnotified while the announced one stays notified" do
      magic_copy = act_show.custom_roles.find_by(name: "Magic")
      aerial_copy = act_show.custom_roles.find_by(name: "Aerial")
      create(:show_person_role_assignment, show: act_show, role: magic_copy, assignable: performer)
      notify!(performer)
      expect(act_show.reload.unnotified_cast_members).to be_empty

      create(:show_person_role_assignment, show: act_show, role: aerial_copy, assignable: performer)

      expect(act_show.reload.unnotified_cast_members.map(&:role_id)).to eq([ aerial_copy.id ])
    end

    it "keeps notified state through lazy materialization" do
      legacy = create(:show, production: act_production)
      legacy.custom_roles.destroy_all
      legacy.update_columns(use_custom_roles: false)
      create(:show_person_role_assignment, show: legacy, role: magic, assignable: performer)
      post manage_casting_show_notify_path(act_production, legacy), params: {
        assignable_keys: [ "Person:#{performer.id}" ], cast_email_draft: { title: "Hi", body: "<div>x</div>" }
      }
      expect(legacy.reload.unnotified_cast_members).to be_empty

      legacy.ensure_custom_running_order!

      # The record followed its act onto the show's copy
      expect(legacy.reload.unnotified_cast_members).to be_empty
      expect(legacy.show_cast_notifications.sole.role.show_id).to eq(legacy.id)
    end
  end
end
