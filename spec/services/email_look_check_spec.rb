# frozen_string_literal: true

require "rails_helper"

# The check on Your look's colors: it speaks only when words would be hard
# to read.
RSpec.describe EmailLookCheck do
  it "says nothing for a color white words read well on" do
    Organization::EMAIL_ACCENTS.each_value { |hex| expect(described_class.for_colors(accent: hex)).to eq([]) }
    expect(described_class.for_colors(accent: "#be123c")).to eq([])
  end

  it "speaks, in a full sentence that names the color, when white words would be hard to read" do
    expect(described_class.for_colors(accent: "#fde047"))
      .to eq([ "White words on this yellow would be hard to read, and so would links in it. Choose a darker color for buttons and lines." ])
    expect(described_class.for_colors(accent: "#ffffff").first).to start_with("White words on this white")
    expect(described_class.for_colors(accent: "#a7f3d0").first).to start_with("White words on this green")
  end

  it "measures how far apart two colors are, and names a color in an everyday word" do
    expect(described_class.contrast("#000000", "#ffffff")).to be_within(0.01).of(21.0)
    expect(described_class.contrast("#ffffff", "#ffffff")).to be_within(0.01).of(1.0)
    expect(described_class.contrast("#ec4899", "#ffffff")).to be > 3.0
    { "#be123c" => "red", "#f97316" => "orange", "#1e3a8a" => "blue", "#047857" => "green", "#7c3aed" => "purple",
      "#ec4899" => "pink", "#111827" => "black", "#9ca3af" => "gray" }.each do |hex, word|
      expect(described_class.color_word(hex)).to eq(word)
    end
  end

  it "reads an organization's own color" do
    organization = create(:organization, email_accent_color: "#fef08a")
    expect(described_class.sentences(organization).size).to eq(1)
    organization.update!(email_accent_color: nil)
    expect(described_class.sentences(organization)).to eq([])
  end
end
