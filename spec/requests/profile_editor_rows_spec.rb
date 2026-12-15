# frozen_string_literal: true

require "rails_helper"

# The editor's lists (Profile refresh, piece 5; Tim, 2026-12-14: "I don't like
# just the whole like four flat button thing"): every row is a grip, a pencil,
# and an X with a mouse, and one menu button on a phone or a tablet. Never a
# row of text buttons.
RSpec.describe "The rows of the profile editor's lists", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def page = Nokogiri::HTML(response.body)

  def menu(row, id) = row.at_css("##{id}-sheet").css("[role='menuitem']").map { |item| item.text.squish }

  # What shows with a mouse and what shows on a phone are told apart by their wrappers.
  def expect_the_chosen_controls(row, grip:)
    if grip
      handle = row.at_css("[data-row-grip]")
      expect(handle["class"]).to include("hidden", "sm:pointer-fine:flex")
      expect(handle["data-action"]).to eq("keydown.up->reorderable#moveUp:prevent keydown.down->reorderable#moveDown:prevent")
      expect(handle["tabindex"]).to eq("0")
    else
      expect(row.at_css("[data-row-grip]")).to be_nil
    end
    expect(row.at_css("[data-row-pencil]")["class"]).to include("hidden", "sm:pointer-fine:inline-flex")
    actions = row.at_css("[data-row-actions]")
    expect(actions.at_css("span")["class"]).to include("hidden", "sm:pointer-fine:inline-flex")
    expect(actions.at_css("div")["class"]).to include("sm:pointer-fine:hidden")
    # Nothing in the row's line is a button with words on it, outside its menu.
    # (The fields its pencil opens, under the line, have Save and Cancel.)
    line = row.matches?("[data-row-line]") || row.at_css("[data-row-line]").nil? ? row : row.at_css("[data-row-line]")
    worded = line.css("button").reject { |button| button["role"] == "menuitem" }.map { |button| button.text.squish }.reject(&:empty?)
    expect(worded).to be_empty
  end

  describe "credits" do
    let!(:improv) { person.performance_sections.create!(name: "Improv", position: 0) }
    let!(:sketch) { person.performance_sections.create!(name: "Sketch", position: 1) }
    let!(:credits) do
      [ "Summer Roast Battle", "Friday Showcase", "Late Show" ].each_with_index.map do |title, at|
        improv.performance_credits.create!(profileable: person, title: title, role: "Host", year_start: 2024 + at, position: at)
      end
    end

    it "gives each credit a grip, a pencil, and an X, and a menu that names what the row can do" do
      get profile_section_path("credits")

      rows = page.css("#performance-history .credit-item")
      expect(rows.map { |row| row["data-row-key"] }).to eq(credits.map { |credit| "credit-#{credit.id}" })
      rows.each { |row| expect_the_chosen_controls(row, grip: true) }

      row = rows[1]
      expect(row.at_css("[data-row-grip]")["class"]).to include("credit-drag-handle")
      expect(row.at_css("[data-row-grip]")["aria-label"]).to include("Move Friday Showcase")
      pencil = row.at_css("button[aria-label='Edit credit']")
      expect(pencil["data-action"]).to eq("click->profile-rows#edit")
      x = row.at_css("[data-row-actions] button[aria-label='Remove credit']")
      expect([ x["data-action"], x["data-remove-title"], x["data-remove-message"] ]).to eq([ "click->profile-rows#remove", "Remove this credit?", "Friday Showcase comes off your profile." ])

      expect(menu(rows[0], "credit-#{credits[0].id}-actions")).to eq([ "Move down", "Edit credit", "Remove credit" ])
      expect(menu(rows[1], "credit-#{credits[1].id}-actions")).to eq([ "Move up", "Move down", "Edit credit", "Remove credit" ])
      expect(menu(rows[2], "credit-#{credits[2].id}-actions")).to eq([ "Move up", "Edit credit", "Remove credit" ])
      edit = rows[1].at_css("#credit-#{credits[1].id}-actions-sheet").css("[role='menuitem']")[2]
      expect(edit["data-action"]).to eq("click->menu-item#close click->profile-rows#edit")
      expect(rows[1].at_css("[role='menuitem']")["data-action"]).to eq("click->menu-item#close reorderable#moveUp")
    end

    it "gives each section's heading the same, and its menu moves the section" do
      get profile_section_path("credits")

      headings = page.css("#performance-history [data-section-heading]")
      expect(headings.map { |heading| heading.at_css("h4").text.squish }).to eq(%w[Improv Sketch])
      headings.each { |heading| expect_the_chosen_controls(heading, grip: true) }
      expect(headings[0].at_css("[data-row-grip]")["class"]).to include("section-drag-handle")
      expect(headings[0].ancestors("[data-position]").first["data-row-key"]).to eq("credit-section-#{improv.id}")
      rename = headings[0].at_css("button[aria-label='Rename section']")
      expect(rename["data-action"]).to eq("click->profile-rows#edit")
      remove = headings[0].at_css("[data-row-actions] button[aria-label='Remove section']")
      expect([ remove["data-action"], remove["data-remove-message"] ]).to eq([ "click->profile-rows#remove", "Improv and its 3 credits come off your profile." ])
      expect(headings[1].at_css("[data-row-actions] button[aria-label='Remove section']")["data-remove-message"]).to eq("Sketch comes off your profile.")
      expect(menu(headings[0], "credit-section-#{improv.id}-actions")).to eq([ "Move down", "Rename section", "Remove section" ])
      expect(menu(headings[1], "credit-section-#{sketch.id}-actions")).to eq([ "Move up", "Rename section", "Remove section" ])
    end

    it "still saves a new order" do
      patch update_profile_path(person), as: :turbo_stream, params: { person: { performance_sections_attributes: { "0" => { id: improv.id, performance_credits_attributes: {
        "0" => { id: credits[0].id, position: 2 }, "1" => { id: credits[1].id, position: 0 }, "2" => { id: credits[2].id, position: 1 }
      } } } } }

      expect(improv.performance_credits.order(:position).pluck(:title)).to eq([ "Friday Showcase", "Late Show", "Summer Roast Battle" ])
      redrawn = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='performance-history'] template")
      expect(redrawn.inner_html).to include("data-row-grip", "credit-drag-handle")
    end
  end

  describe "training" do
    let!(:trainings) do
      [ [ "Conservatory", "The Second City" ], [ "Improv 1 to 5", "iO" ] ].each_with_index.map do |(program, institution), at|
        person.training_credits.create!(program: program, institution: institution, year_start: 2020 + at, position: at)
      end
    end

    it "gives each row a grip, a pencil, and an X, and a menu" do
      get profile_section_path("training")

      rows = page.css("#training [data-row-key]")
      expect(rows.map { |row| row["data-row-key"] }).to eq(trainings.map { |training| "training-#{training.id}" })
      rows.each { |row| expect_the_chosen_controls(row, grip: true) }
      expect(rows[0].at_css("[data-row-grip]")["class"]).to include("training-drag-handle")
      pencil = rows[0].at_css("button[aria-label='Edit training']")
      expect(pencil["data-action"]).to eq("click->profile-rows#edit")
      x = rows[0].at_css("[data-row-actions] button[aria-label='Remove training']")
      expect([ x["data-action"], x["data-remove-message"] ]).to eq([ "click->profile-rows#remove", "Conservatory comes off your profile." ])
      expect(menu(rows[0], "training-#{trainings[0].id}-actions")).to eq([ "Move down", "Edit training", "Remove training" ])
      expect(menu(rows[1], "training-#{trainings[1].id}-actions")).to eq([ "Move up", "Edit training", "Remove training" ])
    end
  end

  describe "links" do
    let!(:instagram) { person.socials.create!(platform: "instagram", handle: "danamorris") }
    let!(:site) { person.socials.create!(platform: "website", handle: "danamorris.com", name: "My site") }

    it "gives each link a pencil and an X with no grip, a menu, and no text links" do
      get profile_section_path("links")

      rows = page.css("#social-media [data-social-row]")
      expect(rows.size).to eq(2)
      rows.each { |row| expect_the_chosen_controls(row, grip: false) }
      expect(page.at_css("#social-media").css("button, a").map { |control| control["class"].to_s }).not_to include(a_string_including("text-pink-500"))

      row = rows.find { |link| link["data-social-row"] == site.id.to_s }
      pencil = row.at_css("button[aria-label='Edit link']")
      expect(pencil["data-action"]).to eq("click->profile-modals#openEditSocial")
      expect([ pencil["data-social-id"], pencil["data-social-platform"], pencil["data-social-handle"], pencil["data-social-name"] ]).to eq([ site.id.to_s, "website", "danamorris.com", "My site" ])
      x = row.at_css("[data-row-actions] button[aria-label='Remove link']")
      expect([ x["data-action"], x["data-form-id"], x["type"] ]).to eq([ "click->profile-modals#removeSocial", "remove-social-#{site.id}", "button" ])
      expect(menu(row, "social-#{site.id}-actions")).to eq([ "Edit link", "Remove link" ])

      # The form the X sends, once the performer says yes.
      form = row.at_css("form#remove-social-#{site.id}")
      expect(form.at_css("input[name='person[socials_attributes][0][id]']")["value"]).to eq(site.id.to_s)
      expect(form.at_css("input[name='person[socials_attributes][0][_destroy]']")["value"]).to eq("1")
      expect(form.css("button")).to be_empty
    end

    it "removes the link the form names" do
      patch update_profile_path(person), params: { person: { socials_attributes: { "0" => { id: site.id, _destroy: "1" } } } }

      expect(person.socials.reload.map(&:platform)).to eq([ "instagram" ])
    end
  end
end
