# frozen_string_literal: true

require "rails_helper"

# A video's player goes on a public profile, built from a link somebody
# typed. The link has to be a whole web address, the id taken out of it has
# to look like an id, and the player is built with every attribute escaped.
RSpec.describe ProfileVideo do
  let(:person) { create(:person) }

  def video(url)
    described_class.new(profileable: person, title: "Reel", url: url, position: 0).tap(&:valid?)
  end

  describe "the link" do
    it "takes an ordinary web address" do
      expect(video("https://www.youtube.com/watch?v=dQw4w9WgXcQ").errors[:url]).to be_empty
      expect(video("http://example.com/reel.mp4").errors[:url]).to be_empty
    end

    it "refuses a web address with markup after it" do
      crafted = video(%(https://youtu.be/abc"></iframe><script>alert(1)</script>))

      expect(crafted.errors[:url]).to include("must be a valid URL")
    end

    it "refuses a link that isn't http or https, or has no site" do
      [ "javascript:alert(1)//https://youtu.be/dQw4w9WgXcQ", "data:text/html,<script>alert(1)</script>",
        "ftp://example.com/reel.mp4", "http://", "not a link" ].each do |url|
        expect(video(url).errors[:url]).to include("must be a valid URL"), url
      end
    end
  end

  # What a performer's page needs to play a video in place.
  describe "playing in the page" do
    it "gives the player's address, built from the id, and starts it when asked" do
      reel = video("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=30")

      expect(reel).to be_playable
      expect(reel.embed_src).to eq("https://www.youtube.com/embed/dQw4w9WgXcQ")
      expect(reel.embed_src(autoplay: true)).to eq("https://www.youtube.com/embed/dQw4w9WgXcQ?autoplay=1")
      expect(video("https://vimeo.com/123456789").embed_src(autoplay: true)).to eq("https://player.vimeo.com/video/123456789?autoplay=1")
    end

    it "knows a YouTube video's picture, and no other site's" do
      expect(video("https://youtu.be/dQw4w9WgXcQ").poster_url).to eq("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
      expect(video("https://vimeo.com/123456789").poster_url).to be_nil
      expect(video("https://www.youtube.com/watch?v=abc%22%3E%3Cscript%3E").poster_url).to be_nil
    end

    it "can't play a site it has no player for, and names that site by its address" do
      clip = video("https://www.instagram.com/reel/abc123/")

      expect(clip).not_to be_playable
      expect(clip.site_name).to eq("instagram.com")
      expect(video("https://vimeo.com/123456789").site_name).to eq("Vimeo")
    end

    it "has a name to show when none was given" do
      expect(described_class.new(profileable: person, url: "https://vimeo.com/123456789").tap(&:valid?).display_title).to eq("Vimeo video")
      expect(video("https://vimeo.com/123456789").display_title).to eq("Reel")
    end
  end

  describe "#embed_html" do
    it "is a YouTube player for a watch link, a short link, and an embed link" do
      [ "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=30", "https://youtu.be/dQw4w9WgXcQ?si=abc",
        "https://www.youtube.com/embed/dQw4w9WgXcQ?start=5" ].each do |url|
        html = video(url).embed_html

        expect(html).to be_html_safe
        expect(html).to include('src="https://www.youtube.com/embed/dQw4w9WgXcQ"'), url
        expect(html).to start_with("<iframe").and end_with("</iframe>")
      end
    end

    it "is a Vimeo player" do
      expect(video("https://vimeo.com/123456789").embed_html).to include('src="https://player.vimeo.com/video/123456789"')
    end

    it "is a Google Drive player" do
      id = "1AbC_dEfGhIjKlMnOpQrStUvWxYz-0123"

      expect(video("https://drive.google.com/file/d/#{id}/view?usp=sharing").embed_html)
        .to include(%(src="https://drive.google.com/file/d/#{id}/preview"))
      expect(video("https://drive.google.com/open?id=#{id}").embed_html)
        .to include(%(src="https://drive.google.com/file/d/#{id}/preview"))
    end

    it "is nothing for a link with no player" do
      expect(video("https://example.com/reel.mp4").embed_html).to be_nil
      expect(video("https://www.youtube.com/shorts/hjwbwagZtE0").embed_html).to be_nil
    end

    # A good web address can still carry markup: the id is decoded out of it.
    it "is nothing when the id decoded out of a good address isn't an id" do
      [ "https://www.youtube.com/watch?v=abc%22%3E%3Cscript%3Ealert(1)%3C/script%3E",
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ%22+onload%3D%22alert(1)",
        "https://drive.google.com/open?id=1AbC_dEfGhIjKl%22%3E%3Cscript%3E" ].each do |url|
        crafted = video(url)

        expect(crafted.errors[:url]).to be_empty, url
        expect(crafted.embed_html).to be_nil, url
      end
    end

    # A row saved before the link was checked properly.
    it "is nothing for a stored link with markup in it" do
      stored = described_class.create!(profileable: person, title: "Reel", url: "https://youtu.be/dQw4w9WgXcQ")
      stored.update_column(:url, %(https://youtu.be/abc"></iframe><script>alert(1)</script>))

      expect(stored.reload.embed_html).to be_nil
      expect(stored.safe_url).to be_nil
    end
  end
end
