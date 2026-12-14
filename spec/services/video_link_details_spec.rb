# frozen_string_literal: true

require "rails_helper"

RSpec.describe VideoLinkDetails do
  let(:person) { create(:person) }

  def video(url) = ProfileVideo.new(profileable: person, url: url).tap(&:valid?)

  def site_answers(status, body = "")
    allow(VideoLinkDetails).to receive(:fetch).and_return([ status, body.is_a?(String) ? body : body.to_json ])
  end

  it "asks YouTube by the video's own address, built from its id, and reads the name" do
    site_answers(200, { title: "  Dana Morris:  stand-up reel 2026 ", thumbnail_url: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg" })

    details = described_class.for(video("https://youtu.be/dQw4w9WgXcQ?si=tracking"))

    expect(described_class).to have_received(:fetch)
      .with("https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DdQw4w9WgXcQ")
    expect(details).to have_attributes(answered: true, found: true, plays_here: true, title: "Dana Morris: stand-up reel 2026", duration_seconds: nil)
  end

  it "reads Vimeo's name, picture, and length" do
    site_answers(200, { title: "Reel", thumbnail_url: "https://i.vimeocdn.com/video/1_640.jpg", duration: 168 })

    details = described_class.for(video("https://vimeo.com/123456789"))

    expect(described_class).to have_received(:fetch).with("https://vimeo.com/api/oembed.json?url=https%3A%2F%2Fvimeo.com%2F123456789")
    expect(details).to have_attributes(title: "Reel", poster_url: "https://i.vimeocdn.com/video/1_640.jpg", duration_seconds: 168, plays_here: true)
  end

  it "keeps no picture from TikTok, whose pictures stop working" do
    site_answers(200, { title: "Crowd work", thumbnail_url: "https://p16.tiktokcdn.com/expiring.jpg" })

    expect(described_class.for(video("https://www.tiktok.com/@dana/video/7301234567890123456"))).to have_attributes(title: "Crowd work", poster_url: nil)
  end

  it "says a private video, or one that can't play elsewhere, can't play here" do
    [ 401, 403 ].each do |status|
      site_answers(status, "Unauthorized")
      expect(described_class.for(video("https://youtu.be/dQw4w9WgXcQ"))).to have_attributes(answered: true, found: true, plays_here: false)
    end
  end

  it "says a video its site doesn't have wasn't found" do
    site_answers(404, "Not Found")

    expect(described_class.for(video("https://vimeo.com/1"))).to have_attributes(answered: true, found: false, plays_here: false)
  end

  it "concludes nothing when the site can't be reached or answers nonsense" do
    site_answers(503)
    expect(described_class.for(video("https://vimeo.com/123456789")).answered).to be(false)

    site_answers(200, "<html>not json</html>")
    expect(described_class.for(video("https://vimeo.com/123456789")).answered).to be(false)

    allow(described_class).to receive(:fetch).and_raise(Net::OpenTimeout)
    expect(described_class.for(video("https://vimeo.com/123456789")).answered).to be(false)
  end

  it "asks nothing of a site that can't be asked, or for a link with no video in it" do
    allow(described_class).to receive(:fetch)

    [ "https://www.instagram.com/reel/C8abcDEF_-1/", "https://drive.google.com/file/d/1AbC_dEfGhIjKlMnOpQrStUvWxYz-0123/view",
      "https://example.com/reel.mp4", "https://www.youtube.com/watch?v=abc%22%3E%3Cscript%3E" ].each do |url|
      expect(described_class.for(video(url))).to be_nil, url
    end
    expect(described_class).not_to have_received(:fetch)
  end

  describe ProfileVideoDetailsJob do
    it "fills in a video saved without being asked about" do
      clip = create_clip("https://vimeo.com/123456789")
      site_answers(200, { title: "Reel 2026", thumbnail_url: "https://i.vimeocdn.com/video/1_640.jpg", duration: 61 })

      described_class.perform_now(clip)

      expect(clip.reload).to have_attributes(found_title: "Reel 2026", duration_seconds: 61, plays_here: true)
      expect(clip.details_checked_at).to be_present
    end

    it "changes nothing when the site can't be reached" do
      clip = create_clip("https://vimeo.com/123456789")
      site_answers(503)

      described_class.perform_now(clip)

      expect(clip.reload).to have_attributes(details_checked_at: nil, plays_here: nil)
    end

    it "asks nothing about a video already asked about" do
      clip = create_clip("https://vimeo.com/123456789")
      clip.update_column(:details_checked_at, 1.day.ago)
      site_answers(200, { title: "Other" })

      described_class.perform_now(clip)

      expect(VideoLinkDetails).not_to have_received(:fetch)
    end

    def create_clip(url) = ProfileVideo.create!(profileable: person, url: url)
  end
end
