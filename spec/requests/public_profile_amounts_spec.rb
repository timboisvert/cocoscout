# frozen_string_literal: true

require "rails_helper"

# A public profile with one of something, and with a great many (screens 50,
# 51, 59, 60, 63, and 64; Tim, 2026-12-15: "Way 1 of each").
RSpec.describe "A public profile with very little or a great deal on it", type: :request do
  let(:org) { create(:organization, name: "Blue Room Theater") }
  let(:production) { create(:production, organization: org, name: "The Friday Showcase") }
  let(:role) { create(:role, production: production, name: "Host") }
  let!(:person) { create(:person, name: "Dana Morris", public_key: "danamorris", headline: "Comic and host") }

  def page = Nokogiri::HTML(response.body)
  def open! = get("/danamorris")
  def credit!(title, **rest) = person.performance_credits.create!({ title: title, role: "Host", year_start: 2024 }.merge(rest))

  def cast!(days)
    create(:show, production: production, date_and_time: days.days.from_now.change(hour: 20), public_profile_visible: true).tap do |show|
      create(:show_person_role_assignment, show: show, assignable: person, role: role)
      show.finalize_casting!
    end
  end

  def video!(number) = person.profile_videos.create!(title: "Clip #{number}", url: "https://vimeo.com/12345678#{number}")

  describe "one of something" do
    it "gives one date a single line, and two their cards" do
      first = cast!(5)
      open!
      expect(page.css("[data-coming-line]").map { |line| line["data-coming-date"] }).to eq([ "show-#{first.id}" ])
      expect(page.at_css("[data-coming-line]").text).to include("The Friday Showcase", "Host", "8:00 PM")

      cast!(6)
      open!
      expect(page.css("[data-coming-line]")).to be_empty
      expect(page.css("[data-coming-date]").size).to eq(2)
    end

    it "puts one credit, training, and skills beside the one video, with no table" do
      video!(1)
      credit!("The Tuesday Trick", location: "A magic lounge")
      person.training_credits.create!(institution: "Magic Lounge", year_start: 2022)
      person.profile_skills.create!(category: "specialty_skills", skill_name: "Close-Up Magic")
      open!

      beside = page.at_css("[data-parts='beside']")
      expect(beside.css("h2").map(&:text)).to eq(%w[Credits Training Skills])
      expect(beside.text.squish).to include("The Tuesday Trick Host · A magic lounge · 2024", "Magic Lounge", "Close-Up Magic")
      expect(beside.parent.at_css("#reel")).to be_present
      expect(page.css("table, [data-credits-stacked]")).to be_empty
    end

    it "stands them side by side when there is no video, or several" do
      credit!("The Tuesday Trick")
      person.training_credits.create!(institution: "Magic Lounge", year_start: 2022)
      open!
      expect(page.at_css("[data-parts]")["data-parts"]).to eq("across")

      2.times { |n| video!(n) }
      open!
      expect(page.css("[data-parts]").map { |parts| parts["data-parts"] }).to eq([ "across" ])
    end

    it "gives three credits their table, with training and skills under it" do
      video!(1)
      3.times { |n| credit!("Show #{n}") }
      person.training_credits.create!(institution: "Magic Lounge", year_start: 2022)
      open!

      expect(page.at_css("section#credits [data-credits-table]")).to be_present
      expect(page.css("#credits").size).to eq(1)
      expect(page.at_css("[data-parts='across']").css("h2").map(&:text)).to eq([ "Training" ])
    end
  end

  # Screens 67 to 69 (Tim, 2026-12-15).
  describe "photos" do
    def photo!(number) = person.profile_headshots.new(position: number, is_primary: number.zero?).tap do |photo|
      photo.image.attach(io: StringIO.new(Vips::Image.black(8, 10, bands: 3).pngsave_buffer), filename: "photo-#{number}.png", content_type: "image/png")
      photo.save!
    end

    it "never shows the headshot again: one or two others are small under it, and three or more are a section" do
      photo!(0)
      open!
      expect(page.at_css("[data-headshot]")).to be_nil
      expect(page.at_css("#photos")).to be_nil

      2.times { |n| photo!(n + 1) }
      open!
      expect(page.css("[data-headshot] > button img").map { |img| img["alt"] }).to eq([ "Dana Morris" ])
      expect(page.css("[data-small-photos] img").map { |img| img["alt"] }).to eq([ "Dana Morris, photo 2", "Dana Morris, photo 3" ])
      expect(page.at_css("#photos")).to be_nil

      photo!(3)
      open!
      expect(page.at_css("[data-small-photos]")).to be_nil
      expect(page.css("#photos button img").map { |img| img["alt"] }).to eq([ "Dana Morris, photo 2", "Dana Morris, photo 3", "Dana Morris, photo 4" ])
      # The headshot still opens large, which Photos used to be the way to.
      expect(page.at_css("[data-headshot] > button")["data-action"]).to eq("profile-gallery#open")
    end

    it "shows only the headshot when headshots are kept off the public profile" do
      3.times { |n| photo!(n) }
      person.update!(headshots_visible: false)
      open!
      expect(page.at_css("[data-top] img")["alt"]).to eq("Dana Morris")
      expect(page.at_css("[data-headshot]")).to be_nil
    end
  end

  # Screen 81.
  describe "the columns of a list of credits" do
    def columns = page.css("[data-credits-table] thead")&.first&.css("th")&.map(&:text)

    it "are only the ones some credit in the list has" do
      3.times { |n| credit!("Show #{n}", role: nil) }
      open!
      expect(columns).to eq(%w[Year Show])
      expect(page.css("[data-credits-table] tbody tr").first.css("td").size).to eq(2)

      credit!("The Wolves", role: nil, location: "Blue Room Theater")
      open!
      expect(columns).to eq(%w[Year Show With])

      credit!("Rent", role: "Mark")
      open!
      expect(columns).to eq(%w[Year Show Role With])
    end
  end

  describe "a great many" do
    # What a visitor sees before pressing anything.
    def shown(selector) = page.css(selector).reject { |element| element.ancestors.any? { |above| above.key?("hidden") } || element.key?("hidden") }
    def buttons = page.css("[data-show-more-button]").map { |button| button.text.squish }

    it "shows the first three dates, and the rest behind Show all dates, with no count" do
      6.times { |n| cast!(5 + n) }
      open!
      expect(shown("[data-coming-date]").size).to eq(3)
      expect(page.css("[data-coming-date]").size).to eq(6)
      expect(buttons).to eq([ "Show all dates" ])
    end

    it "never hides only one or two" do
      5.times { |n| cast!(5 + n) }
      7.times { |n| credit!("Show #{n}") }
      open!
      expect(shown("[data-coming-date]").size).to eq(5)
      expect(shown("[data-credits-table] tbody tr").size).to eq(7)
      # A phone starts with four, so three are behind its button.
      expect(shown("[data-credits-stacked] li").size).to eq(4)
      expect(buttons).to eq([ "Show all 7" ])
    end

    it "shows the first few credits, training, and skills, and all of each when asked" do
      9.times { |n| credit!("Show #{n}") }
      8.times { |n| person.training_credits.create!(institution: "School #{n}", year_start: 2010 + n, position: n) }
      20.times { |n| person.profile_skills.create!(category: "specialty_skills", skill_name: "Trick #{n}") }
      open!

      expect(shown("[data-credits-table] tbody tr").size).to eq(5)
      expect(page.css("[data-credits-table] [data-all-credits] tbody tr").size).to eq(9)
      expect(shown("#training p").size).to eq(4)
      expect(page.css("#training p").size).to eq(8)
      expect(shown("#skills li").size).to eq(12)
      expect(page.css("#skills [data-show-more-target='rest'] li").size).to eq(20)
      expect(buttons).to eq([ "Show all 9", "Show all 9", "Show all 8", "Show all 20" ])
    end
  end

  describe "a long bio" do
    let(:paragraph) { "Dana has hosted the Friday showcase for nine years. " * 7 }

    it "shows its start, with the whole of it behind Read more" do
      person.update!(bio: [ paragraph.strip, "The second paragraph. " * 20, "The end." ].join("\n\n"))
      open!
      expect(page.at_css("[data-bio-start]").text.squish).to eq(paragraph.squish)
      expect(page.at_css("[data-bio-whole]")).to have_attributes(text: include("The second paragraph.", "The end."))
      expect(page.at_css("[data-bio-whole]").key?("hidden")).to be(true)
      expect(page.at_css("[data-bio] button").text).to eq("Read more")
    end

    it "ends at a sentence when it is one long paragraph, and at a word when it has no sentences" do
      person.update!(bio: paragraph * 4)
      open!
      start = page.at_css("[data-bio-start]").text.squish
      expect(start).to end_with("for nine years.")
      expect(start.length).to be_between(150, 450)

      person.update!(bio: "comic host writer " * 60)
      open!
      expect(page.at_css("[data-bio-start]").text.squish).to match(/(comic|host|writer)…\z/)
    end

    it "shows most bios whole" do
      person.update!(bio: paragraph)
      open!
      expect(page.at_css("[data-bio]").text.squish).to eq(paragraph.squish)
      expect(page.at_css("[data-bio-start]")).to be_nil
      expect(response.body).not_to include("Read more")
    end
  end
end
