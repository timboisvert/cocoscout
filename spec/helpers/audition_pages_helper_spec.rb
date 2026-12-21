# frozen_string_literal: true

require "rails_helper"

RSpec.describe AuditionPagesHelper, type: :helper do
  # Tim, 2026-12-21: "No video at this time" was offered as "Watch the video on Video".
  it "shows words typed where the video link goes as words, and a link as a player" do
    words = helper.audition_video("No video at this time ")
    expect(words).to include("No video at this time", "data-video-words")
    expect(words).not_to include("<a", "Watch the video")
    expect(helper.audition_video("https://vimeo.com/1239953067/569a60a29f")).to include("player.vimeo.com/video/1239953067?h=569a60a29f")
    expect(helper.audition_video("https://example.com/clip")).to include("Opens in a new tab")
  end
end
