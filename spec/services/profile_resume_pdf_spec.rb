# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# The résumé a performer's profile makes: what their public profile shows,
# as a PDF, and nothing they keep off it.
RSpec.describe ProfileResumePdf do
  let(:person) do
    create(:person, name: "Dana Morris", public_key: "danamorris", headline: "Comic and host", city: "Chicago",
                    union_status: "Non-union", representation: "Lakeshore Talent", email: "dana@example.com", phone: "3125550100")
  end

  def words(person, today: Date.new(2026, 12, 14))
    bytes = described_class.new(person, address: "cocoscout.com/danamorris", today: today).render
    PDF::Reader.new(StringIO.new(bytes)).pages.map(&:text).join("\n").squeeze(" ")
  end

  def fill!
    section = person.performance_sections.create!(name: "Stand-up and hosting", position: 0)
    person.performance_credits.create!(performance_section: section, title: "The Friday Showcase", role: "Host", location: "Blue Room Theater", year_start: 2026)
    person.performance_credits.create!(title: "Open mic at Lou's", role: "Comic", year_start: 2022)
    person.training_credits.create!(institution: "Lakeshore Improv School", program: "Conservatory", year_start: 2022, year_end: 2024)
    person.training_credits.create!(institution: "Pig Iron", program: "", location: "Philadelphia", year_start: 2025, ongoing: true)
    person.profile_skills.create!(category: "comedy_styles", skill_name: "Crowd Work")
    person.profile_skills.create!(category: "languages", skill_name: "Spanish")
  end

  it "has the performer's name, what they do, their standing, the address, and each part of their profile" do
    fill!

    text = words(person)

    expect(text).to include("Dana Morris", "Comic and host · Chicago", "Non-union · Represented by Lakeshore Talent", "cocoscout.com/danamorris")
    expect(text).to include("STAND-UP AND HOSTING", "The Friday Showcase", "Host", "Blue Room Theater")
    expect(text).to include("OTHER CREDITS", "Open mic at Lou's", "Comic")
    expect(text).to include("TRAINING", "Conservatory", "Lakeshore Improv School, 2022 to 2024", "Philadelphia, 2025 to now")
    expect(text).to include("SKILLS", "Crowd Work, Spanish.")
    expect(text).to include("Reel, photos, and coming dates: cocoscout.com/danamorris", "December 2026")
  end

  it "never carries an email address or a phone number" do
    fill!

    expect(words(person)).not_to include("dana@example.com", "3125550100", "312")
  end

  it "leaves out what the performer keeps off their public profile" do
    fill!
    person.update!(performance_credits_visible: false, profile_skills_visible: false)

    text = words(person)

    expect(text).to include("TRAINING", "Conservatory")
    expect(text).not_to include("The Friday Showcase", "OTHER CREDITS", "SKILLS", "Crowd Work")
  end

  it "calls credits with no section Credits, and has no standing line when there is none" do
    person.update!(union_status: nil, representation: nil)
    person.performance_credits.create!(title: "Open mic at Lou's", role: "Comic", year_start: 2022)

    text = words(person)

    expect(text).to include("CREDITS", "Open mic at Lou's")
    expect(text).not_to include("OTHER CREDITS", "Represented by")
  end

  it "keeps going onto more pages, each with the last line, and prints a name the built-in font can't" do
    person.update!(name: "Dana Mórris 🎭")
    60.times { |number| person.performance_credits.create!(title: "A show with a long name that wraps onto a second line, number #{number}", role: "Performer", year_start: 2020) }

    reader = PDF::Reader.new(StringIO.new(described_class.new(person, address: "cocoscout.com/danamorris").render))

    expect(reader.page_count).to be > 1
    expect(reader.pages.map(&:text)).to all(include("Reel, photos, and coming dates: cocoscout.com/danamorris"))
    expect(reader.pages.first.text).to include("Dana Mórris")
  end

  it "has nothing to make from a profile with no credit, training, or skill, or with all three kept off it" do
    expect(described_class.new(person, address: "").anything?).to be(false)

    fill!
    expect(described_class.new(person.reload, address: "").anything?).to be(true)

    person.update!(performance_credits_visible: false, training_credits_visible: false, profile_skills_visible: false)
    expect(described_class.new(person.reload, address: "").anything?).to be(false)
  end

  it "is enough for a button at three credits and training entries in all, counting only what is on the public profile" do
    person.profile_skills.create!(category: "comedy_styles", skill_name: "Improv")
    2.times { |n| person.performance_credits.create!(title: "Show #{n}", year_start: 2024) }
    expect(described_class.new(person.reload, address: "").enough?).to be(false)

    person.training_credits.create!(institution: "Conservatory", year_start: 2022)
    expect(described_class.new(person.reload, address: "").enough?).to be(true)

    person.update!(performance_credits_visible: false)
    expect(described_class.new(person.reload, address: "").enough?).to be(false)
  end

  it "names its file for the performer" do
    expect(described_class.filename(person)).to eq("dana-morris-resume.pdf")
  end
end
