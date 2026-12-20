# frozen_string_literal: true

require "rails_helper"

# A sign-up for a manager (1.5.3): the New sign-up window in place of the
# wizard, the sign-up's page of dates and spots, its Settings, and the
# windows in a person's dot menu.
RSpec.describe "A sign-up's pages", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Standup Open Mic") }
  let!(:first_date) { create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 19, min: 30)) }
  let!(:second_date) { create(:show, production: production, date_and_time: 10.days.from_now.change(hour: 19, min: 30)) }
  let!(:rehearsal) { create(:show, :rehearsal, production: production, date_and_time: 5.days.from_now) }
  let(:maya) { create(:person, name: "Maya Chen") }

  before do
    org.people << maya
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def html = Nokogiri::HTML(response.body)

  def make(**params)
    post manage_create_sign_up_path, params: { sign_up: { name: "Open mic", production_id: production.id, dates: "every", event_type: "show",
                                                          spots: "number", spot_count: 4, selection: "choose" }.merge(params) }
    SignUpForm.order(:id).last
  end

  describe "the New sign-up window" do
    it "opens with the production's kinds of dates and its dates" do
      get manage_new_sign_up_path
      expect(response).to have_http_status(:ok)
      window = html.at_css("#new-signup")
      expect(window.text).to include("Which dates", "Every date of a kind", "One date", "A number of spots", "An open list",
                                     "They choose a spot", "They get the next one", "Hold back one spot in every", "Change that, and everything else, in its Settings.")
      expect(window.css("select[name='sign_up[event_type]'] option").map { |o| o["value"] }).to include("all", "show", "rehearsal")
      expect(window.css("select[name='sign_up[show_id]'] option").map { |o| o["value"] }).to eq([ first_date, rehearsal, second_date ].map { |s| s.id.to_s })
    end

    it "makes a sign-up for every date of a kind, numbered, and opens its page" do
      form = make
      expect(response).to redirect_to(manage_signups_form_path(production, form))
      expect(form).to have_attributes(scope: "repeated", event_matching: "event_types", event_type_filter: [ "show" ], slot_generation_mode: "numbered",
                                      slot_count: 4, slot_selection_mode: "choose_slot", schedule_mode: "relative", opens_days_before: 7, closes_mode: "event_start")
      expect(form.sign_up_form_instances.map(&:show_id)).to contain_exactly(first_date.id, second_date.id)
      expect(form.sign_up_form_instances.first.sign_up_slots.count).to eq(4)
      expect(form.short_code).to be_present
      follow_redirect!
      expect(response.body).to include("Open mic was created")
    end

    it "holds one spot in every few back for walk-ins when asked" do
      form = make(spot_count: 10, hold: "1", hold_every: 5)
      expect(form.sign_up_form_holdouts.sole).to have_attributes(holdout_type: "every_n", holdout_value: 5, reason: "Held for walk-ins")
      slots = form.sign_up_form_instances.first.sign_up_slots.order(:position)
      expect(slots.select(&:is_held?).map(&:position)).to eq([ 5, 10 ])
      expect(slots.find(&:is_held?).held_reason).to eq("Held for walk-ins")
    end

    it "makes a sign-up for one date as an open list, where people get the next place" do
      form = make(dates: "one", show_id: rehearsal.id, spots: "open", selection: "choose")
      expect(form).to have_attributes(scope: "single_event", show_id: rehearsal.id, slot_generation_mode: "open_list", slot_selection_mode: "auto_assign")
      expect(form.sign_up_form_instances.sole.sign_up_slots.sum(:capacity)).to eq(NewSignUp::OPEN_LIST_UNLIMITED)
    end

    it "comes back with what was entered when something is missing" do
      expect { make(name: " ", dates: "one", show_id: "") }.not_to change(SignUpForm, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("#new-signup [role=alert]")).to be_present
    end
  end

  describe "a weekly sign-up's dates" do
    # Twelve more Thursdays after the two above. Four show at first, from the
    # next one coming; Earlier and Later show four more each, in the page,
    # and every date but the one open now is gray (Tim, 2026-12-19).
    let!(:weeks) { (1..12).map { |n| create(:show, production: production, date_and_time: (10 + 7 * n).days.from_now.change(hour: 19, min: 30)) } }
    let!(:form) { make }

    def rows = html.at_css("[data-sign-up-dates]").css("[data-date-window-target=row]")
    def shown = rows.reject { |row| row.key?("hidden") }.map { |row| row.at_css("a span").text }

    it "shows the next four dates, with Later for the rest and gray for those not open" do
      get manage_signups_form_path(production, form)
      expect(rows.size).to eq(14)
      expect(shown).to eq([ first_date, second_date, *weeks.first(2) ].map { |show| show.date_and_time.strftime("%A, %B %-d") })
      list = html.at_css("[data-sign-up-dates]")
      expect(list.at_css("[data-date-window-target=earlier]")).to be_key("hidden")
      expect(list.at_css("[data-date-window-target=later]")).not_to be_key("hidden")
      expect(list.at_css("[data-controller=date-window]").to_h.slice("data-date-window-start-value", "data-date-window-end-value", "data-date-window-step-value")).to eq("data-date-window-start-value" => "0", "data-date-window-end-value" => "3", "data-date-window-step-value" => "4")
      expect(rows.first["data-date-tone"]).to eq("chosen")
      expect(rows.drop(1).map { |row| row["data-date-tone"] }).to all(eq("gray"))
    end

    it "starts from a far date once it is chosen" do
      far = form.sign_up_form_instances.find_by!(show: weeks.last)
      get manage_signups_form_path(production, form, instance_id: far.id)
      expect(shown).to eq([ weeks.last.date_and_time.strftime("%A, %B %-d") ])
      expect(html.at_css("[data-sign-up-dates] a[aria-current=page]").text).to include(weeks.last.date_and_time.strftime("%A, %B %-d"))
      expect(html.at_css("[data-sign-up-dates] [data-date-window-target=earlier]")).not_to be_key("hidden")
    end

    it "keeps past dates above the coming ones, behind Earlier, with a Today line between" do
      past = create(:show, production: production, date_and_time: 6.days.ago.change(hour: 19, min: 30))
      form.sign_up_form_instances.find_or_create_by!(show: past)
      get manage_signups_form_path(production, form)
      expect(rows.first.at_css("a span").text).to eq(past.date_and_time.strftime("%A, %B %-d"))
      expect(rows.first).to be_key("hidden")
      today = html.at_css("[data-sign-up-dates] [data-date-window-target=today]")
      expect(today.text.squish).to eq("Today")
      expect(today).to be_key("hidden")
      expect(html.at_css("[data-sign-up-dates] [data-date-window-target=earlier]")).not_to be_key("hidden")
    end
  end

  describe "the sign-up's page" do
    let!(:form) { make }
    let(:instance) { form.sign_up_form_instances.find_by!(show: first_date) }
    let!(:registration) { instance.sign_up_slots.order(:position).first.register!(person: maya) }

    it "lists the dates, the chosen date's spots, and a dot menu for each person" do
      get manage_signups_form_path(production, form)
      expect(response).to have_http_status(:ok)
      expect(html.at_css("h1").text).to eq("Open mic")
      expect(html.at_css("[data-sign-up-dates]").text).to include(first_date.date_and_time.strftime("%A, %B %-d"), "1 of 4", second_date.date_and_time.strftime("%A, %B %-d"))
      rows = html.css("[data-sign-up-spots] [data-spot-row]")
      expect(rows.first.text).to include("Maya Chen")
      expect(rows.first.css("[role=menuitem], button, a").map { |el| el.text.squish }).to include("Move to another spot", "What they do", "Add to a talent pool", "Cast in a show", "Cancel this spot")
      expect(rows.map { |row| row["data-spot-row"] }).to eq(%w[taken open open open])
      # The pill gives the day and time it closes (Tim, 2026-12-19).
      closes = instance.closes_at.in_time_zone
      expect(html.at_css("[data-sign-up-date-tools] [data-date-state=open]").text).to eq("Open until #{closes.strftime('%B %-d at %-l:%M %p').squish}")
      # Option D (Tim, 2026-12-19): the sign-up's own things up top, the
      # link bar with Visit, Copy, and QR among them, and Settings.
      header = html.at_css("[data-sign-up-header]")
      expect(header.at_css("[data-sign-up-link] [data-copy-url-target=button]")["data-url"]).to end_with("/s/#{form.short_code}")
      expect(header.at_css("[data-sign-up-link]").text.squish).to include("Visit", "Copy", "QR")
      expect(header.at_css("[data-tool=Settings] a")["href"]).to eq(manage_settings_signups_form_path(production, form))
      # The date's own things by its heading.
      expect(html.css("[data-sign-up-date-tools] [data-tool]").map { |tool| tool["data-tool"] }).to eq([ "Print the list", "Message everyone" ])
      # Icons alone, their words the tooltip (Tim, 2026-12-19).
      expect(html.css("[data-sign-up-date-tools] [data-tool] a, [data-sign-up-date-tools] [data-tool] button").map { |el| [ el.text.squish, el["title"] ] }).to eq([ [ "", "Print the list" ], [ "", "Message everyone" ] ])
      # The dot menu keeps the rare ones only.
      expect(html.css("#sign-up-actions-sheet [role=menuitem]").map { |el| el.text.squish }).to eq([ "Preview the form", "Turn off sign-ups", "Archive" ])
    end

    # Tim, 2026-12-19: the count is the public spots, and says nothing of
    # the held-back ones. An empty spot is one button, "Open" or "Held back"
    # with a + where a person's dots are, and the reason is not on the page.
    it "counts the public spots only, and draws held spots like open ones" do
      held = instance.sign_up_slots.order(:position).to_a.last(2)
      held.each { |slot| slot.update!(is_held: true, held_reason: "Hold for walk-ins") }
      get manage_signups_form_path(production, form)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-sign-up-dates]").text.squish).to include("1 of 2")
      expect(page.at_css("[data-sign-up-dates]").text).not_to include("held back")
      expect(page.at_css("[data-sign-up-date-tools]").text).not_to include("Hold for walk-ins")
      held_rows = page.css("[data-spot-row=held]")
      expect(held_rows.map { |row| row.text.squish }).to all(end_with("Held back"))
      expect(held_rows.map(&:name)).to all(eq("button"))
      expect(held_rows.map { |row| row["data-action"] }).to all(eq("add-sign-up-person#open"))
      open_row = page.css("[data-spot-row=open]").first
      expect(open_row.name).to eq("button")
      expect(open_row.text.squish).to end_with("Open")
      expect(open_row["aria-label"]).to start_with("Add someone to spot")
      expect(page.css("[data-sign-up-spots]").text).not_to include("Add someone", "Hold for walk-ins")
      # Move offers the open spots first, the first of them chosen, and the
      # held-back ones after, under their own heading, never chosen.
      expect(page.at_css("#move-spot [data-move-spots=open] input[checked]")).to be_present
      expect(page.css("#move-spot [data-move-spots=held] label").map { |label| label.text.squish }).to all(include("Hold for walk-ins"))
      expect(page.css("#move-spot [data-move-spots=held] input[checked]")).to be_empty
      # On a phone, the date is a row with its label and an arrow.
      # It names the date and its time, and nothing else (Tim, 2026-12-19).
      expect(page.at_css("[data-sign-up-date-row]").text.squish).to eq("Date #{instance.show.date_and_time.strftime('%A, %B %-d')} · #{instance.show.date_and_time.strftime('%-l:%M %p').strip}")

      ada = create(:person, name: "Ada Actor")
      org.people << ada
      post manage_register_signups_form_path(production, form), params: { slot_id: held.first.id, person_id: ada.id }
      get manage_signups_form_path(production, form)
      expect(Nokogiri::HTML(response.body).at_css("[data-sign-up-dates]").text.squish).to include("1 of 2")

      bea = create(:person, name: "Bea Bard")
      org.people << bea
      post manage_register_signups_form_path(production, form), params: { slot_id: held.last.id, person_id: bea.id }
      get manage_signups_form_path(production, form)
      text = Nokogiri::HTML(response.body).at_css("[data-sign-up-dates]").text
      expect(text).to include("1 of 2")
      expect(text).not_to include("held back")
    end

    it "previews the page people really get, where nothing is saved" do
      get manage_preview_signups_form_path(production, form)
      frame = html.at_css("iframe[data-sign-up-preview=computer]")
      expect(frame["src"]).to include("/my/signups/#{form.short_code}/form", "preview=1")

      get frame["src"]
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      expect(page.text).to include("Choose a spot", "This is a preview. Nothing chosen here is saved.")
      expect(page.at_css("[data-public-form-submit] button[type=submit]")["disabled"]).to be_present
      expect(page.at_css("#sign-up-form")["data-spot-choice-locking-value"]).to eq("false")
    end

    it "takes attendance by the date on the night and after, never ahead" do
      get manage_signups_form_path(production, form, instance_id: instance.id)
      expect(html.css("[data-sign-up-date-tools] [data-tool]").map { |tool| tool["data-tool"] }).not_to include("Take attendance")
      expect(html.at_css("#sign-up-attendance")).to be_nil

      first_date.update!(date_and_time: 2.hours.ago)
      get manage_signups_form_path(production, form, instance_id: instance.id)
      expect(html.css("[data-sign-up-date-tools] [data-tool]").map { |tool| tool["data-tool"] }).to include("Take attendance")
      expect(html.at_css("#sign-up-attendance [data-attendance-modal-attendance-url-value]")).to be_present
    end

    it "adds someone to an open spot, moves them, and cancels the spot" do
      ada = create(:person, name: "Ada Actor")
      org.people << ada
      spot = instance.sign_up_slots.order(:position).second
      post manage_register_signups_form_path(production, form), params: { slot_id: spot.id, person_id: ada.id }
      expect(spot.sign_up_registrations.active.sole.person).to eq(ada)

      target = instance.sign_up_slots.order(:position).fourth
      patch manage_move_registration_signups_form_path(production, form, registration), params: { target_slot_id: target.id }
      expect(registration.reload.sign_up_slot).to eq(target)

      delete manage_cancel_registration_signups_form_path(production, form, registration)
      expect(registration.reload.status).to eq("cancelled")
    end

    it "opens What they do, and saves it" do
      get manage_does_signups_person_path(production, form, registration)
      expect(html.at_css("#sign-up-person-window").text).to include("What Maya Chen does", "Find what they do", "Chosen")
      patch manage_does_signups_person_path(production, form, registration), params: { does: [ "Stand-up" ], new_does: [ "Juggling" ] }
      expect(CastingLabels.new(org).names_by_person([ maya.id ], CastingLabel::DOES)[maya.id]).to contain_exactly("Stand-up", "Juggling")
    end

    it "opens the talent pools, and puts them in one" do
      pool = create(:talent_pool, :for_any, organization: org, name: "Comics")
      get manage_pools_signups_person_path(production, form, registration)
      expect(html.at_css("#sign-up-person-window").text).to include("Talent pools for Maya Chen", "Find a talent pool", "Comics", "Organization")
      patch manage_pools_signups_person_path(production, form, registration), params: { pool_ids: [ pool.id ] }
      expect(pool.talent_pool_memberships.where(member: maya)).to exist
    end

    it "casts them in a part on a date that is cast, and notifies nobody" do
      role = create(:role, production: production, name: "Host")
      first_date.update!(casting_enabled: true)
      get manage_cast_signups_person_path(production, form, registration)
      expect(html.css("#sign-up-person-window option").map { |o| o["value"] }).to include("#{first_date.id}:#{role.id}")
      expect { post manage_cast_signups_person_path(production, form, registration), params: { part: "#{first_date.id}:#{role.id}" } }
        .to change { first_date.show_person_role_assignments.where(assignable: maya, role: role).count }.by(1)
      follow_redirect!
      expect(response.body).to include("Nobody is notified")
    end
  end

  describe "Settings" do
    let!(:form) { make }

    it "opens every section" do
      Manage::SignUpFormSettingsController::SECTIONS.each do |key, label|
        get manage_settings_section_signups_form_path(production, form, section: key)
        expect(response).to have_http_status(:ok), "#{key} gave #{response.status}"
        expect(html.at_css("[data-settings-card]")).to be_present
        expect(response.body).to include(label) if key != "questions"
      end
    end

    it "saves opening and closing, and times each date again" do
      patch manage_update_settings_signups_form_path(production, form, section: "opening"),
            params: { opens_days: 2, opens_hours: 0, closes: "before", closes_hours: 3, early: "disabled", early_days: 45 }
      expect(response).to redirect_to(manage_settings_section_signups_form_path(production, form, section: "opening"))
      instance = form.sign_up_form_instances.find_by!(show: first_date)
      expect(instance.reload.opens_at).to be_within(1.minute).of(first_date.date_and_time - 2.days)
      expect(instance.closes_at).to be_within(1.minute).of(first_date.date_and_time - 3.hours)
    end

    it "asks before fewer spots takes someone's, then moves them into an open one" do
      instance = form.sign_up_form_instances.find_by!(show: first_date)
      held = instance.sign_up_slots.order(:position).fourth.register!(person: maya)
      patch manage_update_settings_signups_form_path(production, form, section: "spots"), params: { spots: "number", spot_count: 2, selection: "choose", registrations_per_person: 1 }
      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("#settings-ask").text).to include("Fewer spots?", "Maya Chen")
      expect(form.reload.slot_count).to eq(4)

      patch manage_update_settings_signups_form_path(production, form, section: "spots"),
            params: { spots: "number", spot_count: 2, selection: "choose", registrations_per_person: 1, confirmed: "1", affected: "reassign" }
      expect(form.reload.slot_count).to eq(2)
      expect(held.reload.status).to eq("confirmed")
      expect(instance.sign_up_slots.reload.count).to eq(2)
    end

    it "asks before taking dates off that people are signed up for" do
      instance = form.sign_up_form_instances.find_by!(show: second_date)
      instance.sign_up_slots.first.register!(person: maya)
      patch manage_update_settings_signups_form_path(production, form, section: "dates"), params: { matching: "event_types", event_types: [ "rehearsal" ] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(html.at_css("#settings-ask").text).to include("Take dates off?", "Maya Chen")
      expect(form.sign_up_form_instances.reload.map(&:show_id)).to include(second_date.id)
    end

    it "holds spots back" do
      patch manage_update_settings_signups_form_path(production, form, section: "holding"), params: { hold: "1", every: 2, reason: "Walk-ins", holdback_visible: "1" }
      expect(form.sign_up_form_holdouts.sole).to have_attributes(holdout_type: "every_n", holdout_value: 2, reason: "Walk-ins")
    end

    # Review, 2026-12-20: switching holding off left the spots held.
    it "frees the held spots when holding is switched off" do
      patch manage_update_settings_signups_form_path(production, form, section: "holding"), params: { hold: "1", every: 2, reason: "Walk-ins", holdback_visible: "1" }
      expect(form.sign_up_slots.where(is_held: true)).to exist
      patch manage_update_settings_signups_form_path(production, form, section: "holding"), params: { hold: "0" }
      expect(form.sign_up_form_holdouts.reload).to be_empty
      expect(form.sign_up_slots.where(is_held: true)).not_to exist
    end

    # Review, 2026-12-20: with names hidden and no date open, the sign-up's
    # link was an error page.
    it "opens the sign-up's link when names are hidden" do
      form.update!(show_registrations: false)
      get my_sign_up_form_path(form.short_code)
      expect(response.status).to be < 500
      get my_sign_up_form_path(form.short_code, preview: 1)
      expect(response).to have_http_status(:ok)
    end
  end
end
