# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261214230000_credits_keep_the_order_their_page_shows")

# Credits and training in the profile editor (Profile refresh, piece 5): a
# new one is typed into the fields at the top, an old one is changed where
# it sits, sections are optional, and the page lists everything in the order
# the editor does.
RSpec.describe "Editing credits and training on a profile", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def page = Nokogiri::HTML(response.body)

  def save(attributes) = patch(update_profile_path(person), as: :turbo_stream, params: { person: attributes })

  def redrawn(target) = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='#{target}'] template")

  def notice = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='notice-container'] template").text.squish

  describe "the window that adds a credit" do
    it "holds fields with no name until Add is pressed, so nothing else in the form adds a half-typed credit" do
      improv = person.performance_sections.create!(name: "Improv")
      get profile_section_path("credits")

      fields = page.css("#performance-history [data-add-panel='credit'] [data-add-fields] [data-name]")
      expect(fields.map { |field| field["data-name"][/\[(\w+)\]\z/, 1] }).to eq(%w[title role location year_start year_end ongoing section_choice new_section_name link_url notes])
      expect(fields.map { |field| field["name"] }.compact).to be_empty
      expect(fields[3]["value"]).to eq(Time.current.year.to_s)
      expect(fields[6].css("option").map { |option| [ option.text, option["value"] ] }).to eq([ [ "No section", "" ], [ "Improv", improv.id.to_s ], [ "New section", "new" ] ])
      # The name of a new section is asked for only once "New section" is chosen.
      expect(page.at_css("#performance-history [data-add-panel='credit'] [data-new-section]")["hidden"]).not_to be_nil
    end

    # Tim, 2026-12-14: adding a credit belongs in a modal, with the whole set of fields.
    it "is closed until its button opens it, at every size, and adds one credit or one after another" do
      get profile_section_path("credits")

      panel = page.at_css("#performance-history [data-add-panel='credit']")
      expect(panel["hidden"]).not_to be_nil
      expect(panel["class"]).to include("fixed", "inset-0")
      expect(panel["class"]).not_to include("max-sm:")
      expect(panel.at_css("[role='dialog']")["aria-label"]).to eq("Add a credit")
      openers = page.css("#performance-history [data-add-buttons] button").map { |button| [ button.text.squish, button["data-action"], button["data-panel"] ] }
      expect(openers).to eq([ [ "Add a credit", "click->profile-rows#openAdd", "credit" ], [ "Add a section", "click->profile-rows#openAdd", "section" ] ])
      expect(panel.css("[data-panel-box] > div:last-child button").map { |button| [ button.text.squish, button["data-action"], button["data-again"] ] })
        .to eq([ [ "Cancel", "click->profile-rows#cancel", nil ], [ "Add and start another", "click->profile-rows#add", "true" ], [ "Add credit", "click->profile-rows#add", nil ] ])
    end

    it "adds a section in a window of its own" do
      get profile_section_path("credits")

      panel = page.at_css("#performance-history [data-add-panel='section']")
      expect(panel["hidden"]).not_to be_nil
      expect(panel.at_css("[role='dialog']")["aria-label"]).to eq("Add a section")
      expect(panel.at_css("[data-add-fields] input[data-name='person[performance_sections_attributes][1000000][name]']")["name"]).to be_nil
      expect(panel.css("[data-section-suggestions] button").map { |button| button["data-fill"] }).to include("Theater", "Film")
    end
  end

  describe "adding a credit" do
    it "needs no section: the credit is in one plain list, on the editor and on the page" do
      save(performance_credits_attributes: { "1000000" => { title: "The Friday Showcase", role: "Host", location: "Blue Room Theater", year_start: "2026", section_choice: "" } })

      credit = person.performance_credits.sole
      expect([ credit.title, credit.role, credit.location, credit.year_start, credit.performance_section_id ]).to eq([ "The Friday Showcase", "Host", "Blue Room Theater", 2026, nil ])
      row = redrawn("performance-history").at_css("[data-loose-credits] .credit-item")
      expect(row.at_css("[data-row-title]").text).to eq("The Friday Showcase")
      expect(row.at_css("[data-row-line]").text.squish).to include("Host · Blue Room Theater · 2026")
      expect(redrawn("performance-history").at_css("[data-loose-credits] h4")).to be_nil

      get "/danamorris"
      list = page.at_css("section#credits [data-credit-list]")
      expect(list.at_css("h3")).to be_nil
      expect(list.css("th").map(&:text)).to eq(%w[Year Show Role With])
      expect(list.css("tbody td").map { |cell| cell.text.squish }).to eq([ "2026", "The Friday Showcase", "Host", "Blue Room Theater" ])
    end

    it "goes into the section chosen, above the first credit that is older" do
      improv = person.performance_sections.create!(name: "Improv")
      newer = improv.performance_credits.create!(profileable: person, title: "Harold Night", year_start: 2025, position: 0)
      older = improv.performance_credits.create!(profileable: person, title: "Late Show", year_start: 2021, position: 1)

      save(performance_credits_attributes: { "1000000" => { title: "Summer Roast Battle", year_start: "2023", section_choice: improv.id.to_s } })

      expect(improv.performance_credits.reload.order(:position).pluck(:title)).to eq([ "Harold Night", "Summer Roast Battle", "Late Show" ])
      expect([ newer.reload.position, older.reload.position ]).to eq([ 0, 2 ])
    end

    it "makes a new section when one is named, and uses the section of that name when there is one" do
      save(performance_credits_attributes: { "1000000" => { title: "Harold Night", year_start: "2024", section_choice: "new", new_section_name: "Improv" } })
      save(performance_credits_attributes: { "1000000" => { title: "Late Show", year_start: "2023", section_choice: "new", new_section_name: " improv " } })

      section = person.performance_sections.sole
      expect(section.name).to eq("Improv")
      expect(section.performance_credits.order(:position).pluck(:title)).to eq([ "Harold Night", "Late Show" ])
    end

    it "never puts a credit under a section on somebody else's profile" do
      theirs = create(:person).performance_sections.create!(name: "Theirs")

      save(performance_credits_attributes: { "1000000" => { title: "Not mine", year_start: "2024", section_choice: theirs.id.to_s } })

      expect(PerformanceCredit.count).to eq(0)
      expect(notice).to eq("That section is no longer on your profile.")
    end

    it "says what stopped a save in the editor's own words" do
      save(performance_credits_attributes: { "1000000" => { title: "Too early", year_start: "1800" } })

      expect(PerformanceCredit.count).to eq(0)
      expect(notice).to eq("The year must be greater than or equal to 1900")
    end

    it "makes a link of an address typed without its start" do
      save(performance_credits_attributes: { "1000000" => { title: "Reviewed", year_start: "2024", link_url: " blueroom.org/friday " } })

      expect(person.performance_credits.sole.link_url).to eq("https://blueroom.org/friday")
    end
  end

  describe "changing a credit where it sits" do
    let!(:improv) { person.performance_sections.create!(name: "Improv", position: 0) }
    let!(:sketch) { person.performance_sections.create!(name: "Sketch", position: 1) }
    let!(:credit) { improv.performance_credits.create!(profileable: person, title: "Harold Night", role: "Team member", year_start: 2022, year_end: 2024, notes: "Weekly, for two years.", position: 0) }

    it "draws the credit's own fields under its row, closed, with what it holds" do
      get profile_section_path("credits")

      row = page.at_css("#performance-history .credit-item")
      panel = row.at_css("[data-row-panel]")
      expect(panel["hidden"]).not_to be_nil
      prefix = "person[performance_sections_attributes][0][performance_credits_attributes][0]"
      values = %w[title role location year_start year_end link_url].to_h { |field| [ field, panel.at_css("input[name='#{prefix}[#{field}]']")["value"] ] }
      expect(values).to eq("title" => "Harold Night", "role" => "Team member", "location" => nil, "year_start" => "2022", "year_end" => "2024", "link_url" => nil)
      expect(panel.at_css("textarea[name='#{prefix}[notes]']").text.strip).to eq("Weekly, for two years.")
      chosen = panel.at_css("select[name='#{prefix}[section_choice]'] option[selected]")
      expect([ chosen.text, chosen["value"] ]).to eq([ "Improv", improv.id.to_s ])
      expect(panel.css("button[data-action]").map { |button| [ button.text.squish, button["data-action"] ] })
        .to include([ "Save", "click->profile-rows#save" ], [ "Cancel", "click->profile-rows#cancel" ])
    end

    it "saves what was changed" do
      save(performance_sections_attributes: { "0" => { id: improv.id, performance_credits_attributes: { "0" => {
        id: credit.id, title: "Harold Night", role: "Team member, Paper Lanterns", location: "Lakeshore Improv School", year_start: "2022", ongoing: "1", section_choice: improv.id.to_s
      } } } })

      credit.reload
      expect([ credit.role, credit.location, credit.ongoing, credit.year_end ]).to eq([ "Team member, Paper Lanterns", "Lakeshore Improv School", true, nil ])
    end

    it "moves it to another section when only the section is changed" do
      sketch.performance_credits.create!(profileable: person, title: "Newer sketch", year_start: 2025, position: 0)

      save(performance_sections_attributes: { "0" => { id: improv.id, performance_credits_attributes: { "0" => { id: credit.id, section_choice: sketch.id.to_s } } } })

      expect(credit.reload.performance_section).to eq(sketch)
      expect(sketch.performance_credits.reload.order(:position).pluck(:title)).to eq([ "Newer sketch", "Harold Night" ])
    end

    it "takes it out of every section when No section is chosen" do
      save(performance_sections_attributes: { "0" => { id: improv.id, performance_credits_attributes: { "0" => { id: credit.id, section_choice: "" } } } })

      expect(credit.reload.performance_section_id).to be_nil
      expect(redrawn("performance-history").at_css("[data-loose-credits] h4").text).to eq("Other credits")
    end

    it "renames a section, and adds one that goes last" do
      save(performance_sections_attributes: { "0" => { id: improv.id, name: "Long-form improv" }, "1000000" => { name: "Stand-up" } })

      expect(person.performance_sections.reload.order(:position).pluck(:name)).to eq([ "Long-form improv", "Sketch", "Stand-up" ])
    end

    it "offers the sections not yet used, and a name of the performer's own" do
      get profile_section_path("credits")

      offered = page.css("#performance-history [data-section-suggestions] button").map { |button| button["data-fill"] }
      expect(offered).to include("Theater", "Stand-Up Comedy")
      expect(offered).not_to include("Improv")
      own = page.at_css("#new-section-name")
      expect([ own["data-name"], own["name"] ]).to eq([ "person[performance_sections_attributes][1000000][name]", nil ])
    end
  end

  describe "the page" do
    it "lists credits and training in the editor's order, with each one's note" do
      improv = person.performance_sections.create!(name: "Improv")
      improv.performance_credits.create!(profileable: person, title: "Older, moved to the top", year_start: 2019, position: 0, notes: "The one I am proudest of.")
      improv.performance_credits.create!(profileable: person, title: "Newer", year_start: 2025, position: 1)
      person.performance_credits.create!(title: "On its own", year_start: 2020)
      person.training_credits.create!(institution: "iO", program: "Improv 1 to 5", year_start: 2018, position: 0, notes: "With the house team.")
      person.training_credits.create!(institution: "The Second City", program: "Conservatory", year_start: 2023, position: 1)

      get "/danamorris"

      lists = page.css("section#credits [data-credit-list]")
      expect(lists.map { |list| list.at_css("h3")&.text }).to eq([ "Improv", "Other credits" ])
      expect(lists[0].css("tbody tr td:nth-child(2)").map { |cell| cell.children.first.text.squish }).to eq([ "Older, moved to the top", "Newer" ])
      expect(lists[0].at_css("[data-credit-note]").text).to eq("The one I am proudest of.")
      expect(page.css("section#training strong").map(&:text)).to eq([ "Improv 1 to 5", "Conservatory" ])
      expect(page.at_css("[data-training-note]").text).to eq("With the house team.")
    end
  end

  describe "training" do
    it "adds an entry with no program's name, above the first that is older" do
      person.training_credits.create!(institution: "iO", program: "Improv 1 to 5", year_start: 2018, position: 0)

      save(training_credits_attributes: { "1000000" => { institution: "Marlena Ruiz", program: "", year_start: "2024", ongoing: "1" } })

      expect(person.training_credits.reload.order(:position).pluck(:institution, :program, :ongoing)).to eq([ [ "Marlena Ruiz", "", true ], [ "iO", "Improv 1 to 5", false ] ])
      rows = redrawn("training").css("[data-row]")
      expect(rows.map { |row| row.at_css("[data-row-title]").text }).to eq([ "Marlena Ruiz", "Improv 1 to 5" ])
      expect(rows[0].at_css("[data-row-line]").text.squish).to include("2024-Present")
    end

    it "draws each entry's own fields in its window, and a window that adds one, its fields with no name" do
      training = person.training_credits.create!(institution: "The Second City", program: "Conservatory", year_start: 2022, year_end: 2024, position: 0)
      get profile_section_path("training")

      panel = page.at_css("#training [data-row][data-training-id='#{training.id}'] [data-row-panel]")
      expect(panel["hidden"]).not_to be_nil
      expect(panel.at_css("input[name='person[training_credits_attributes][0][institution]']")["value"]).to eq("The Second City")
      add = page.css("#training [data-add-panel='training'] [data-name]")
      expect(add.map { |field| field["data-name"][/\[(\w+)\]\z/, 1] }).to eq(%w[institution program year_start year_end ongoing notes])
      expect(add.map { |field| field["name"] }.compact).to be_empty
      expect(page.at_css("#training [data-add-panel='training']")["hidden"]).not_to be_nil
      expect(page.at_css("#training [data-add-buttons] button").text.squish).to eq("Add training")
    end
  end

  # The page used to sort every list newest first and ignore the editor's
  # order. The migration keeps each page as it was, unless its owner had
  # dragged the list, whose order the page now shows.
  describe "the order lists had before the page followed the editor" do
    let(:improv) { person.performance_sections.create!(name: "Improv") }

    def credit(title, year, position, made)
      improv.performance_credits.create!(profileable: person, title: title, year_start: year, position: position, created_at: made)
    end

    it "puts a list nobody dragged in the order its page showed, newest first" do
      credit("Typed first, 2019", 2019, 1, 3.days.ago)
      credit("Typed second, 2024", 2024, 2, 2.days.ago)
      credit("Typed third, 2021", 2021, 3, 1.day.ago)

      CreditsKeepTheOrderTheirPageShows.new.up

      expect(improv.performance_credits.reload.order(:position).pluck(:title)).to eq([ "Typed second, 2024", "Typed third, 2021", "Typed first, 2019" ])
    end

    it "leaves a list its owner dragged as they left it" do
      credit("Typed first, dragged last", 2024, 2, 3.days.ago)
      credit("Typed second, dragged first", 2019, 0, 2.days.ago)
      credit("Typed third, dragged to the middle", 2021, 1, 1.day.ago)

      CreditsKeepTheOrderTheirPageShows.new.up

      expect(improv.performance_credits.reload.order(:position).pluck(:position, :title)).to eq(
        [ [ 0, "Typed second, dragged first" ], [ 1, "Typed third, dragged to the middle" ], [ 2, "Typed first, dragged last" ] ]
      )
    end

    it "does the same for training" do
      person.training_credits.create!(institution: "A", program: "Typed first, 2018", year_start: 2018, position: 1, created_at: 2.days.ago)
      person.training_credits.create!(institution: "B", program: "Typed second, 2023", year_start: 2023, position: 2, created_at: 1.day.ago)
      other = create(:person)
      other.training_credits.create!(institution: "C", program: "Dragged first", year_start: 2018, position: 1, created_at: 1.day.ago)
      other.training_credits.create!(institution: "D", program: "Dragged second", year_start: 2023, position: 2, created_at: 2.days.ago)

      CreditsKeepTheOrderTheirPageShows.new.up

      expect(person.training_credits.reload.order(:position).pluck(:program)).to eq([ "Typed second, 2023", "Typed first, 2018" ])
      expect(other.training_credits.reload.order(:position).pluck(:program)).to eq([ "Dragged first", "Dragged second" ])
    end
  end
end
