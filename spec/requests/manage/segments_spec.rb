# frozen_string_literal: true

require "rails_helper"

# Segments, a place of their own under Newsletters (Tim, 2026-12-07): the
# list with the starters in it, the builder and the numbers beside it, and
# a segment's own page.
RSpec.describe "Segments", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:main) { MailingList.main_for!(org) }
  let(:production) { create(:production, organization: org, name: "Boylesque", genre: "variety") }

  let(:other) { create(:organization, :pro, name: "Other House") }
  let(:other_segment) { other.segments.create!(name: "Theirs", rule: {}) }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  def follow(email, name: nil)
    follower = Follower.for!(org, email, name: name)
    main.mailing_list_memberships.create!(follower: follower)
    follower
  end

  # A date the follower bought, recorded the way checkout records it.
  def came(follower, show, at: show.date_and_time - 1.day)
    follower.follower_sources.create!(kind: "checkout", production: show.production, show: show, occurred_at: at)
  end

  def rule_of(*conditions, match: "all") = { "match" => match, "conditions" => conditions }.to_json

  def page = Nokogiri::HTML(response.body)

  before { sign_in(owner) }

  describe "the list" do
    it "has the six starters as real segments, each with its sentence and its people" do
      ann = follow("ann@example.com", name: "Ann Able")
      follow("bea@example.com", name: "Bea Best")
      came(ann, create(:show, production: production, date_and_time: 2.weeks.ago))

      get manage_segments_path
      expect(response).to have_http_status(:ok)
      rows = page.css("[data-segment-row]")
      expect(rows.map { |row| row.at_css("[data-segment-name]").text.squish })
        .to eq([ "Everyone", "Came to a show", "Regulars", "Hasn't been back", "First time lately", "New since your last email" ])
      expect(rows.all? { |row| row.text.include?("Starter") }).to be(true)
      everyone, came_row = rows.first(2)
      expect(everyone.text).to include("Everyone following you")
      expect(everyone.at_css("[data-segment-people]").text.squish).to eq("2")
      expect(came_row.text).to include("Bought tickets to any show")
      expect(came_row.at_css("[data-segment-people]").text.squish).to eq("1")
      expect(rows.first[:href]).to eq(manage_segment_path(org.segments.find_by!(starter_key: "everyone")))
      # No record yet, and nothing written to them: neither is made up.
      expect(response.body).not_to include("Last 30 days")
      expect(response.body).to include("Never")
      expect(response.body).not_to include("Put the starters back")
    end

    it "shows All, Yours, or Starters, and finds a segment by its name" do
      org.segments.create!(name: "Front row regulars", rule: JSON.parse(rule_of({ "type" => "times_at_least", "count" => 5 })))

      get manage_segments_path
      expect(page.css("[data-segment-row]").size).to eq(7)
      expect(page.css("[data-segment-row]").first.text).to include("Front row regulars")
      expect(response.body).to include("Bought tickets to 5 or more shows")

      get manage_segments_path(show: "yours")
      expect(page.css("[data-segment-name]").map { |name| name.text.squish }).to eq([ "Front row regulars" ])
      expect(page.css("[data-segment-row]").first.text).not_to include("Starter")

      get manage_segments_path(show: "starters")
      expect(page.css("[data-segment-row]").size).to eq(6)

      get manage_segments_path(q: "regular")
      expect(page.css("[data-segment-name]").map { |name| name.text.squish }).to eq([ "Front row regulars", "Regulars" ])
    end

    it "shows the change over the record and when a segment was last written to" do
      segment = org.segments.create!(name: "Locals", rule: {})
      segment.segment_days.create!(day: 3.days.ago.to_date, size: 10, joined_count: 0, left_count: 0)
      segment.segment_days.create!(day: Date.current, size: 14, joined_count: 5, left_count: 1)
      org.follower_emails.create!(subject: "News", status: "sent", sent_at: Time.zone.local(2026, 11, 20, 12), kind: "newsletter",
                                  targets: { "list_ids" => [], "segment_ids" => [ segment.id ] })

      get manage_segments_path(show: "yours")
      row = page.at_css("[data-segment-row]")
      expect(response.body).to include("Last 30 days")
      expect(row.text).to include("4 more")
      expect(row.text).to include("November 20")
    end

    it "puts a removed starter back, and never writes over one that was changed" do
      get manage_segments_path
      regulars = org.segments.find_by!(starter_key: "regulars")
      regulars.update!(rule: JSON.parse(rule_of({ "type" => "times_at_least", "count" => 6 })))
      delete manage_segment_path(org.segments.find_by!(starter_key: "lapsed"))
      expect(response).to redirect_to(manage_segments_path)

      get manage_segments_path
      expect(page.css("[data-segment-row]").size).to eq(5)
      expect(response.body).to include("Put the starters back")

      post manage_segments_starters_path
      expect(response).to redirect_to(manage_segments_path(show: "starters"))
      expect(flash[:notice]).to eq("Hasn't been back is back.")
      expect(org.segments.starters.count).to eq(6)
      expect(regulars.reload.rule.dig("conditions", 0, "count")).to eq(6)

      post manage_segments_starters_path
      expect(flash[:notice]).to eq("All six starters are already here.")
      expect(org.segments.starters.count).to eq(6)
    end
  end

  describe "the builder" do
    it "opens for a new segment with the usual first rule, the choices, and where the numbers come from" do
      production
      get manage_new_segment_path
      expect(response).to have_http_status(:ok)
      builder = page.at_css("[data-controller='segment-builder']")
      expect(JSON.parse(builder["data-segment-builder-rule-value"])).to eq("match" => "all", "conditions" => [ { "type" => "bought", "target" => "any", "when" => "ever" } ])
      choices = JSON.parse(builder["data-segment-builder-choices-value"])
      expect(choices["menu"].map { |group| group["label"] }).to eq(%w[Tickets Courses Following Emails People])
      expect(choices["productions"]).to include(a_hash_including("id" => production.id, "name" => "Boylesque"))
      expect(builder["data-segment-builder-count-url-value"]).to eq(manage_segments_count_path)
      expect(response.body).to include("People following you who match", "Save and write to them", "+ Add a rule", "+ Add a group")
      expect(page.at_css("form#segment-form input[name='segment[rule]']")).to be_present
    end

    it "starts from what people did with an email" do
      email = org.follower_emails.create!(subject: "Holiday shows", status: "sent", sent_at: 2.days.ago, kind: "newsletter", targets: {})
      { "opened" => { "type" => "opened", "email" => email.id, "when" => "ever" },
        "clicked" => { "type" => "clicked", "email" => email.id, "link" => "any", "when" => "ever" },
        "bought" => { "type" => "bought_from_email", "email" => email.id },
        "not_opened" => { "type" => "not_opened", "email" => email.id, "when" => "ever" } }.each do |did, condition|
        get manage_new_segment_path(from_email: email.id, did: did)
        expect(response).to have_http_status(:ok)
        rule = JSON.parse(page.at_css("[data-controller='segment-builder']")["data-segment-builder-rule-value"])
        expect(rule["conditions"]).to eq([ condition ]), "for did=#{did}: #{rule.inspect}"
        expect(page.at_css("#segment_name")[:value]).to include("Holiday shows")
      end

      # Another organization's email starts nothing.
      theirs = other.follower_emails.create!(subject: "Not yours", status: "sent", sent_at: 2.days.ago, kind: "newsletter", targets: {})
      get manage_new_segment_path(from_email: theirs.id, did: "opened")
      expect(response.body).not_to include("Not yours")
    end

    it "starts from a date's buyers" do
      show = create(:show, production: production, date_and_time: Time.zone.local(2027, 1, 9, 21))
      get manage_new_segment_path(show: show.id)
      rule = JSON.parse(page.at_css("[data-controller='segment-builder']")["data-segment-builder-rule-value"])
      expect(rule["conditions"]).to eq([ { "type" => "bought", "target" => "show:#{show.id}", "when" => "ever" } ])
      expect(page.at_css("#segment_name")[:value]).to include("Boylesque")

      theirs = create(:show, production: create(:production, organization: other, name: "Elsewhere"))
      get manage_new_segment_path(show: theirs.id)
      expect(response.body).not_to include("Elsewhere")
    end

    it "saves a rule with a group in it, and opens it again to change the rules" do
      rule = { "match" => "all", "conditions" => [
        { "type" => "bought", "target" => "genre:variety", "when" => "within", "amount" => 12, "unit" => "months" },
        { "match" => "any", "conditions" => [
          { "type" => "opened", "email" => "any", "when" => "within", "amount" => 60, "unit" => "days" },
          { "type" => "followed", "when" => "within", "amount" => 30, "unit" => "days" }
        ] }
      ] }
      post manage_segments_path, params: { segment: { name: "Variety crowd", rule: rule.to_json } }
      segment = org.segments.find_by!(name: "Variety crowd")
      expect(response).to redirect_to(manage_segment_path(segment))
      expect(segment.rule).to eq(rule)
      expect(segment).not_to be_starter

      get manage_edit_segment_path(segment)
      expect(response).to have_http_status(:ok)
      expect(JSON.parse(page.at_css("[data-controller='segment-builder']")["data-segment-builder-rule-value"])).to eq(rule)
      expect(page.at_css("form#segment-form")[:action]).to eq(manage_segment_path(segment))

      patch manage_segment_path(segment), params: { segment: { name: "Variety people", rule: rule_of({ "type" => "on_list", "list_id" => main.id }) } }
      expect(response).to redirect_to(manage_segment_path(segment))
      expect(segment.reload.name).to eq("Variety people")
      expect(segment.rule["conditions"]).to eq([ { "type" => "on_list", "list_id" => main.id } ])
    end

    it "does not save a rule with a box left empty, a rule about another organization's things, or a segment with no name" do
      post manage_segments_path, params: { segment: { name: "Half done", rule: rule_of({ "type" => "bought", "target" => "production:" }) } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("One of the rules is not finished")

      theirs = create(:production, organization: other, name: "Elsewhere")
      post manage_segments_path, params: { segment: { name: "Theirs", rule: rule_of({ "type" => "bought", "target" => "production:#{theirs.id}" }) } }
      expect(response).to have_http_status(:unprocessable_content)

      post manage_segments_path, params: { segment: { name: "", rule: rule_of } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(org.segments.yours.count).to eq(0)
    end

    it "saves and hands the segment to a new draft email for \"Save and write to them\"" do
      post manage_segments_path, params: { segment: { name: "Locals", rule: rule_of({ "type" => "on_list", "list_id" => main.id }) } }, as: :json
      segment = org.segments.find_by!(name: "Locals")
      expect(response.parsed_body).to eq("id" => segment.id, "write_url" => manage_follower_emails_path, "segment_id" => segment.id)

      post manage_follower_emails_path, params: { segment_id: segment.id }
      draft = org.follower_emails.order(:id).last
      expect(draft.targets["segment_ids"]).to eq([ segment.id ])
      expect(draft.status).to eq("draft")

      post manage_segments_path, params: { segment: { name: "", rule: rule_of } }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"]).to be_present
    end

    it "still reads a form from before the builder" do
      post manage_segments_path, params: { segment: { name: "Old form" }, match: "all", conditions: { "0" => { type: "times_at_least", count: "3" } } }
      expect(org.segments.find_by!(name: "Old form").rule["conditions"].first).to include("type" => "times_at_least", "count" => 3)
    end
  end

  describe "the numbers beside the rule" do
    let!(:ann) { follow("ann@example.com", name: "Ann Able") }
    let!(:bea) { follow("bea@example.com", name: "Bea Best") }
    let!(:cal) { follow("cal@example.com", name: "Cal Cole").tap(&:unsubscribe!) }
    let(:night) { create(:show, production: production, date_and_time: Time.zone.local(2026, 10, 17, 21)) }

    before do
      came(ann, night)
      came(cal, night)
    end

    it "counts the whole rule, each rule by itself, what is left after each in turn, who can be emailed, and names a few people" do
      rule = rule_of({ "type" => "on_list", "list_id" => main.id }, { "type" => "bought", "target" => "production:#{production.id}", "when" => "ever" })
      post manage_segments_count_path, params: { rule: rule, people: 4 }, as: :json
      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include("total" => 2, "emailable" => 1, "following" => 3, "match" => "all")
      expect(body["parts"]).to eq("0" => 3, "1" => 2)
      expect(body["steps"].map { |step| [ step["own"], step["left"] ] }).to eq([ [ 3, 3 ], [ 2, 2 ] ])
      expect(body["steps"].last["label"]).to eq("Bought tickets to Boylesque")
      expect(body["sentence"]).to eq("Is on the Main list list, and bought tickets to Boylesque.").or eq("Is on the #{main.name} list, and bought tickets to Boylesque.")
      expect(body["people"].map { |person| person["name"] }).to contain_exactly("Ann Able", "Cal Cole")
      expect(body["people"].first["line"]).to include("Boylesque")
    end

    it "answers a rule with a box left empty with which rule, and never with a count" do
      rule = rule_of({ "type" => "on_list", "list_id" => main.id }, { "match" => "any", "conditions" => [ { "type" => "bought", "target" => "show:" } ] })
      post manage_segments_count_path, params: { rule: rule }, as: :json
      expect(response.parsed_body).to eq("unfinished" => [ "1.0" ])
    end

    it "does not count a segment that would contain itself" do
      first = org.segments.create!(name: "First", rule: {})
      second = org.segments.create!(name: "Second", rule: JSON.parse(rule_of({ "type" => "in_segment", "segment_id" => first.id })))
      post manage_segments_count_path, params: { rule: rule_of({ "type" => "in_segment", "segment_id" => second.id }), id: first.id }, as: :json
      expect(response.parsed_body).to eq("loops" => true)
    end

    it "lists a production's dates for a rule about one date, and none of another organization's" do
      night
      coming = create(:show, production: production, date_and_time: 3.weeks.from_now)
      get manage_segments_dates_path(production_id: production.id)
      dates = response.parsed_body["dates"]
      expect(dates.map { |date| date["id"] }).to eq([ coming.id, night.id ])
      expect(dates.last["label"]).to include("Saturday, October 17, 2026")

      get manage_segments_dates_path(production_id: production.id, coming: 1)
      expect(response.parsed_body["dates"].map { |date| date["id"] }).to eq([ coming.id ])

      theirs = create(:production, organization: other, name: "Elsewhere")
      create(:show, production: theirs, date_and_time: 1.week.from_now)
      get manage_segments_dates_path(production_id: theirs.id)
      expect(response.parsed_body["dates"]).to eq([])
    end
  end

  describe "a segment's own page" do
    let!(:ann) { follow("ann@example.com", name: "Ann Able") }
    let!(:bea) { follow("bea@example.com", name: "Bea Best") }
    let(:night) { create(:show, production: production, date_and_time: Time.zone.local(2026, 10, 17, 21)) }
    let(:segment) { org.segments.create!(name: "Boylesque crowd", rule: JSON.parse(rule_of({ "type" => "bought", "target" => "production:#{production.id}", "when" => "ever" }))) }

    before { came(ann, night) }

    it "reads the rule back, counts who is in it, and lists them with what each last came to" do
      get manage_segment_path(segment)
      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include("Boylesque crowd", "Bought tickets to Boylesque.", "Duplicate", "Change the rules", "Write to them", "Who is in it")
      expect(page.at_css("[data-segment-total]").text.squish).to eq("1")
      people = page.css("[data-segment-person]")
      expect(people.size).to eq(1)
      expect(people.first.text).to include("Ann Able", "Boylesque, October 17")
      expect(body).not_to include("Bea Best")
      # Until the daily record exists, nothing is said about change.
      expect(body).not_to include("In it since")
      expect(body).not_to include("Last 30 days")
      # No emails to it: no list of them and nothing about what they sold.
      expect(body).not_to include("Emails to this segment")
      expect(page.at_css("a[href='#{manage_edit_segment_path(segment)}']")).to be_present
      expect(page.at_css("a[href='#{manage_follower_email_start_path(segment_id: segment.id)}']")).to be_present
    end

    it "shows the record once there is one: the change, and since when each person has been in it" do
      SegmentRecord.take!(segment, day: 2.days.ago.to_date)
      came(bea, night)
      SegmentRecord.take!(segment, day: Date.current)

      get manage_segment_path(segment)
      expect(response.body).to include("In it since", "1 more")
      expect(page.css("[data-segment-person]").size).to eq(2)
      expect(page.css("[data-segment-person]").last.text).to include(Date.current.strftime("%B %-d"))
    end

    it "finds a person by name and pages through the rest" do
      31.times { |i| came(follow("p#{i}@example.com", name: format("Person %02d", i)), night) }

      get manage_segment_path(segment)
      expect(page.css("[data-segment-person]").size).to eq(25)
      expect(response.body).to include("1 to 25 of 32")
      get manage_segment_path(segment, page: 2)
      expect(page.css("[data-segment-person]").size).to eq(7)
      get manage_segment_path(segment, q: "person 07")
      expect(page.css("[data-segment-person]").map { |row| row.at_css("[data-person-name]").text.squish }).to eq([ "Person 07" ])
    end

    it "lists the emails sent to it" do
      email = org.follower_emails.create!(subject: "Back in January", status: "sent", sent_at: Time.zone.local(2026, 11, 20, 12), kind: "newsletter",
                                          targets: { "list_ids" => [], "segment_ids" => [ segment.id ] })
      email.follower_email_deliveries.create!(follower: ann, email: ann.email, status: "delivered", sent_at: email.sent_at, opened_at: email.sent_at + 1.hour)
      org.follower_emails.create!(subject: "To someone else", status: "sent", sent_at: 1.day.ago, kind: "newsletter", targets: { "list_ids" => [ main.id ], "segment_ids" => [] })

      get manage_segment_path(segment)
      expect(response.body).to include("Emails to this segment", "Back in January")
      expect(response.body).not_to include("To someone else")
    end

    it "makes a copy to change, never a starter" do
      get manage_segments_path
      starter = org.segments.find_by!(starter_key: "regulars")
      post manage_duplicate_segment_path(starter)
      copy = org.segments.find_by!(name: "Regulars copy")
      expect(response).to redirect_to(manage_edit_segment_path(copy))
      expect(copy).not_to be_starter
      expect(copy.rule).to eq(starter.rule)
    end

    it "is removed without removing anyone, and an email sent to it keeps its report" do
      email = org.follower_emails.create!(subject: "Back in January", status: "sent", sent_at: 2.days.ago, kind: "newsletter",
                                          targets: { "list_ids" => [], "segment_ids" => [ segment.id ] })
      email.follower_email_deliveries.create!(follower: ann, email: ann.email, status: "delivered", sent_at: email.sent_at)
      SegmentRecord.take!(segment)

      expect { delete manage_segment_path(segment) }.not_to change { [ org.followers.count, FollowerEmailDelivery.count, FollowerSource.count ] }
      expect(response).to redirect_to(manage_segments_path)
      expect(org.segments.find_by(id: segment.id)).to be_nil
      expect(SegmentMember.where(segment_id: segment.id)).to be_empty
      get manage_follower_email_path(email)
      expect(response).to have_http_status(:ok)
    end
  end

  it "never opens, changes, copies, or removes another organization's segment" do
    other_segment
    get manage_segment_path(other_segment)
    expect(response).to have_http_status(:not_found)
    get manage_edit_segment_path(other_segment)
    expect(response).to have_http_status(:not_found)
    patch manage_segment_path(other_segment), params: { segment: { name: "Mine now", rule: rule_of } }
    expect(response).to have_http_status(:not_found)
    post manage_duplicate_segment_path(other_segment)
    expect(response).to have_http_status(:not_found)
    delete manage_segment_path(other_segment)
    expect(response).to have_http_status(:not_found)
    expect(other_segment.reload.name).to eq("Theirs")
    expect(other.segments.where(starter_key: nil).count).to eq(1)

    # A rule that names it counts nobody of theirs and cannot be saved.
    post manage_segments_count_path, params: { rule: rule_of({ "type" => "in_segment", "segment_id" => other_segment.id }) }, as: :json
    expect(response.parsed_body).to eq("unfinished" => [ "0" ])
  end
end
