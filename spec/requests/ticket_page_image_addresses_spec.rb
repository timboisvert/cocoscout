# frozen_string_literal: true

require "rails_helper"

# Link previews (Messages, Facebook, Slack) and search engines can't use a
# relative picture address (/rails/active_storage/...), so a ticket page's
# og:image and its Event's image are full ones (the 1.7 plan's "Fix on main
# first" item 7).
RSpec.describe "Ticket pages' picture addresses", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Improvised Animorphs") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 19, min: 30)) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }

  let(:full) { %r{\Ahttp://www\.example\.com/rails/active_storage/} }

  def picture = { io: File.open(Rails.root.join("spec/fixtures/files/test_image.png")), filename: "wide.png", content_type: "image/png" }
  def doc = Nokogiri::HTML(response.body)
  def og_image = doc.at_css('meta[property="og:image"]')&.[]("content")

  def event
    doc.css('script[type="application/ld+json"]').map { |node| JSON.parse(node.text) }.find { |data| data["@type"] == "Event" }
  end

  it "gives a date's page full addresses, in og:image and in the Event, and the production's page in og:image" do
    production.wide_image.attach(picture)

    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response).to have_http_status(:ok)
    expect(og_image).to match(full)
    expect(event["image"]).to match(full)
    # The picture on the page itself is unchanged.
    expect(doc.at_css("img[src^='/rails/active_storage/']")).to be_present

    get tickets_event_path(org: "starsandgarters", event: production.public_key)
    expect(response).to have_http_status(:ok)
    expect(og_image).to match(full)
  end

  it "gives the box office page a full address" do
    profile.wide_image.attach(picture)

    get tickets_box_office_path(org: "starsandgarters")
    expect(response).to have_http_status(:ok)
    expect(og_image).to match(full)
  end

  it "gives a pass's page a full address, its own picture or its first show's" do
    production.wide_image.attach(picture)
    second = TicketListing.create!(show: create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 19)), status: "on_sale")
    pass = org.ticket_passes.create!(name: "Double Feature", price_cents: 3_000, status: "on_sale",
                                     pass_shows_attributes: [ { ticket_tier_id: general.id },
                                                              { ticket_tier_id: second.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20).id } ])

    get tickets_pass_path(org: "starsandgarters", pass: pass.slug)
    expect(response).to have_http_status(:ok)
    expect(og_image).to match(full)

    pass.wide_image.attach(picture)
    get tickets_pass_path(org: "starsandgarters", pass: pass.slug)
    expect(og_image).to match(full)
  end

  it "gives a course's page a full address" do
    course = create(:production, organization: org, name: "Improv 101", production_type: "course")
    run = create(:course_offering, production: course, title: "Improv 101", price_cents: 10_000, capacity: 10)
    create(:show, production: course, course_offering: run, event_type: "class", date_and_time: 10.days.from_now.change(hour: 19))
    course.wide_image.attach(picture)

    get my_course_entry_path(code: run.short_code)
    expect(response).to have_http_status(:ok)
    expect(og_image).to match(full)
  end
end
