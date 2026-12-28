# frozen_string_literal: true

require "rails_helper"

# The top of the audition request form and the sign-up form (Tim,
# 2026-12-28): plain lines of facts under the title and no box, the
# organization's words open, and who is sending it on one quiet line.
RSpec.describe "The top of a performer's audition and sign-up forms", type: :request do
  let(:password) { "Password123!" }
  let(:org) { create(:organization, :pro, name: "Stars and Garters") }
  let(:production) { create(:production, organization: org, name: "Bright Star Circus") }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Maya Chen", email: user.email_address).tap { |p| user.update!(default_person: p) } }

  before do
    create(:profile_headshot, :with_image, profileable: person)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def page = Nokogiri::HTML(response.body)
  def facts = page.at_css("[data-public-form-facts]").css("p").map { |line| line.text.squish }

  describe "the audition request form" do
    def cycle_for(way, **options)
      create(:audition_cycle, production: production, auditions_by: way, form_reviewed: true, resume_required: false,
                              token: SecureRandom.alphanumeric(10).upcase, **options)
    end

    it "says how auditions are held in one plain line, with no card and no subtitle" do
      get my_submit_audition_request_form_path(token: cycle_for("video", closes_at: nil).token)
      expect(facts).to eq([ "Video auditions" ])
      expect(page.at_css("[data-audition-card]")).to be_nil
      expect(page.at_css("main").text).not_to include("Send an audition request\n")
    end

    it "adds when requests close to the same line" do
      closes = 9.days.from_now.change(hour: 17)
      get my_submit_audition_request_form_path(token: cycle_for("in_person", closes_at: closes).token)
      expect(facts).to eq([ "In-person auditions · Requests close #{closes.strftime('%A, %B %-d')}" ])
    end

    it "shows the organization's words open, not folded away" do
      cycle = cycle_for("video", instruction_text: "Send one act of two to seven minutes.")
      get my_submit_audition_request_form_path(token: cycle.token)
      about = page.at_css("[data-public-form-about]")
      expect(about.text).to include("Send one act of two to seven minutes.")
      expect(about["aria-label"]).to eq("About this audition")
      expect(about.name).to eq("div")
      expect(about.at_css("details, summary")).to be_nil
      expect(about.at_css("button").text).to eq("Read more")
    end

    it "says who is requesting on one line, with a small link and no email" do
      get my_submit_audition_request_form_path(token: cycle_for("video").token)
      who = page.at_css("[data-public-form-who]")
      expect(who.text.squish).to eq("Requesting as Maya Chen Change my profile")
      expect(who.text).not_to include(user.email_address)
      expect(who.at_css("a")["href"]).to eq(edit_profile_path(person))
    end
  end

  describe "the sign-up form" do
    let(:location) { create(:location, organization: org, name: "The Garter Room", address1: "114 Main Street") }
    let(:show) { create(:show, production: production, location: location, date_and_time: 3.days.from_now.change(hour: 20)) }
    let(:form) { create(:sign_up_form, :with_short_code, production: production, show: show, name: "Tuesday open mic") }
    let(:instance) { create(:sign_up_form_instance, sign_up_form: form, show: show, closes_at: show.date_and_time) }

    before { 2.times { |i| create(:sign_up_slot, sign_up_form: form, sign_up_form_instance: instance, position: i + 1, name: (i + 1).to_s) } }

    it "says the date and the place in lines under the title, with no card" do
      get my_sign_up_form_path(form.short_code, instance_id: instance.id)
      expect(facts).to eq([ "#{show.date_and_time.strftime('%A, %B %-d')} · #{show.date_and_time.strftime('%-I:%M %p')}", "The Garter Room, 114 Main Street · Directions" ])
      expect(page.at_css("[data-sign-up-date]")).to be_nil
      expect(response.body).not_to include("Sign up for a spot")
    end

    it "says how many spots are open and when sign-ups close where a spot is chosen" do
      get my_sign_up_form_path(form.short_code, instance_id: instance.id)
      list = page.at_css("[data-spot-list]")
      expect(list.at_css("h2").text.squish).to eq("Choose a spot")
      expect(list.at_css("[data-spots-open]").text.squish).to eq("2 of 2 open")
      expect(list.at_css("[data-sign-ups-close]").text.squish).to eq("Sign-ups close when the show starts.")
    end

    it "makes the spots' name column as wide as the longest name, so a time stays on one line" do
      get my_sign_up_form_path(form.short_code, instance_id: instance.id)
      expect(page.css("[data-spot-list] [data-spot] b").map { |name| name["style"] }.uniq).to eq([ "width: 4.0rem" ])

      SignUpSlot.where(sign_up_form_instance: instance).first.update!(name: "12:00 PM")
      get my_sign_up_form_path(form.short_code, instance_id: instance.id)
      expect(page.css("[data-spot-list] [data-spot] b").map { |name| name["style"] }.uniq).to eq([ "width: 5.36rem" ])
    end

    it "says who is signing up on one line" do
      get my_sign_up_form_path(form.short_code, instance_id: instance.id)
      expect(page.at_css("[data-public-form-who]").text.squish).to eq("Signing up as Maya Chen Change my profile")
    end
  end
end
