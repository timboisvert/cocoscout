# frozen_string_literal: true

require "rails_helper"

# Screens 54 to 56 of the profile proposal (Tim, 2026-12-15: "Way 1 of each").
RSpec.describe HeadshotFrame, :headshot_pictures do
  describe ".place" do
    it "keeps someone who stands to one side of a wide picture, where the middle would cut them off" do
      left = described_class.place(picture_of_someone(size: [ 1800, 1000 ], at: [ 250, 450 ]))
      expect([ left.width, left.height, left.top ]).to eq([ 800, 1000, 0 ])
      expect(left.left..(left.left + left.width)).to cover(160..340)

      right = described_class.place(picture_of_someone(size: [ 1800, 1000 ], at: [ 1550, 450 ]))
      expect(right.left..(right.left + right.width)).to cover(1460..1640)
      expect(right).not_to be_by_hand
    end

    it "stays near the top of a tall picture, whatever is bright further down" do
      path = picture_of_someone(size: [ 900, 1900 ], at: [ 450, 300 ])
      shirt = Vips::Image.new_from_file(path).draw_rect([ 240, 90, 10 ], 150, 900, 600, 900, fill: true)
      shirt.jpegsave(bright = path.sub(".jpg", "-shirt.jpg"))
      pictures_made << bright

      placed = described_class.place(bright)
      expect([ placed.width, placed.height ]).to eq([ 900, 1125 ])
      # The middle, where it was cut before, starts at 387 and takes the top of the head off.
      expect(placed.top).to be <= 194
      expect(placed.top..(placed.top + placed.height)).to cover(210..390)
    end

    it "reads a picture as it is seen, however the camera was held" do
      placed = described_class.place(picture_of_someone(size: [ 1800, 1000 ], at: [ 900, 500 ], turned: 6))
      expect([ placed.of_width, placed.of_height ]).to eq([ 1000, 1800 ])
      expect([ placed.width, placed.height ]).to eq([ 1000, 1250 ])
    end

    it "leaves a picture near the frame's own shape, and one that can't be read, as they are" do
      expect(described_class.place(picture_of_someone(size: [ 800, 1000 ], at: [ 400, 400 ]))).to be_nil
      expect(described_class.place(Rails.root.join("spec/fixtures/files/test_document.pdf").to_s.sub("document", "nothing"))).to be_nil
      expect(described_class.place(Rails.root.join("Gemfile").to_s)).to be_nil
    end
  end

  describe ".by_hand" do
    def by_hand(**parts) = described_class.by_hand(**{ left: 0.1, top: 0.0, width: 0.4, of_width: 1800, of_height: 1000 }.merge(parts))

    it "is where the performer put it, in the picture's own pixels" do
      expect(by_hand(left: "0.25").crop).to eq([ 450, 0, 720, 900 ])
      expect(by_hand).to be_by_hand
      expect(by_hand(left: "0.25").share).to eq(left: 0.25, top: 0.0, width: 0.4)
    end

    it "never leaves the picture, and is never wider than it holds or closer than the window zooms" do
      expect(by_hand(left: 0.95, top: 0.9).crop).to eq([ 1080, 100, 720, 900 ])
      expect(by_hand(left: -3, width: 5).crop).to eq([ 0, 0, 800, 1000 ])
      expect(by_hand(width: 0.0001).width).to eq(240)
    end

    it "is nothing for anything that is not a number" do
      expect(by_hand(left: "abc")).to be_nil
      expect(by_hand(width: nil)).to be_nil
      expect(by_hand(top: Float::NAN)).to be_nil
    end
  end

  it "comes back from what was saved, and is nothing for what makes no sense" do
    frame = described_class.new(left: 10, top: 0, width: 800, of_width: 1800, of_height: 1000, by_hand: true)
    again = described_class.from_h(JSON.parse(frame.to_h.to_json))
    expect([ again.crop, again.by_hand? ]).to eq([ [ 10, 0, 800, 1000 ], true ])
    expect(described_class.from_h(nil)).to be_nil
    expect(described_class.from_h({ "left" => 3 })).to be_nil
    expect(described_class.from_h({ "left" => 0, "top" => 0, "width" => 10, "of_width" => 0, "of_height" => 0 })).to be_nil
  end
end
