# frozen_string_literal: true

require "rails_helper"

# A video's player goes on a public profile, built from a link somebody
# typed. The link has to be a whole web address, the id taken out of it has
# to look like an id, and the player is built with every attribute escaped.
RSpec.describe ProfileVideo do
  let(:person) { create(:person) }

  def video(url, title: "Reel")
    described_class.new(profileable: person, title: title, url: url, position: 0).tap(&:valid?)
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
      expect(reel.embed_src(autoplay: true)).to eq("https://www.youtube.com/embed/dQw4w9WgXcQ?autoplay=1&enablejsapi=1")
      expect(video("https://vimeo.com/123456789").embed_src(autoplay: true)).to eq("https://player.vimeo.com/video/123456789?autoplay=1")
    end

    it "knows a YouTube video's picture, and no other site's" do
      expect(video("https://youtu.be/dQw4w9WgXcQ").poster_url).to eq("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
      expect(video("https://vimeo.com/123456789").poster_url).to be_nil
      expect(video("https://www.youtube.com/watch?v=abc%22%3E%3Cscript%3E").poster_url).to be_nil
    end

    it "can't play a site it has no player for, and names that site by its address" do
      clip = video("https://www.facebook.com/watch/?v=123456789")

      expect(clip).not_to be_playable
      expect(clip.site_name).to eq("facebook.com")
      expect(video("https://vimeo.com/123456789").site_name).to eq("Vimeo")
    end

    it "plays an Instagram reel or post, and not a link to a whole account" do
      reel = video("https://www.instagram.com/reel/C8abcDEF_-1/?igsh=xyz")
      post = video("https://instagram.com/p/C8abcDEF_-1/")
      named = video("https://www.instagram.com/danamorris/reel/C8abcDEF_-1/")
      account = video("https://www.instagram.com/danamorris/")

      expect(reel).to be_instagram.and be_playable.and be_tall
      expect(reel.embed_src(autoplay: true)).to eq("https://www.instagram.com/reel/C8abcDEF_-1/embed/")
      expect(post.embed_src).to eq("https://www.instagram.com/p/C8abcDEF_-1/embed/")
      expect(named.embed_src).to eq("https://www.instagram.com/reel/C8abcDEF_-1/embed/")
      expect(reel.site_name).to eq("Instagram")
      expect(account).to be_instagram
      expect(account).not_to be_playable
      expect(video("https://www.instagram.com/reel/abc%22%3E%3Cscript%3E/")).not_to be_playable
      expect(video("https://notinstagram.com/reel/C8abcDEF_-1/")).to be_other
    end

    it "plays a TikTok video from its number, and not a short link that has none" do
      clip = video("https://www.tiktok.com/@danamorris/video/7301234567890123456?lang=en")

      expect(clip).to be_tiktok.and be_playable.and be_tall
      expect(clip.embed_src).to eq("https://www.tiktok.com/player/v1/7301234567890123456")
      expect(clip.embed_src(autoplay: true)).to eq("https://www.tiktok.com/player/v1/7301234567890123456?autoplay=1")
      expect(clip.site_name).to eq("TikTok")
      expect(video("https://vm.tiktok.com/ZMabc123/")).not_to be_playable
    end

    it "plays a YouTube Short in a tall player, and a live video in a wide one" do
      short = video("https://www.youtube.com/shorts/hjwbwagZtE0?feature=share")
      live = video("https://www.youtube.com/live/hjwbwagZtE0")

      expect(short.embed_src).to eq("https://www.youtube.com/embed/hjwbwagZtE0")
      expect(short).to be_tall
      expect(live.embed_src).to eq("https://www.youtube.com/embed/hjwbwagZtE0")
      expect(live).not_to be_tall
      expect(video("https://www.youtube.com/watch?v=dQw4w9WgXcQ")).not_to be_tall
    end

    it "has a name to show when none was given" do
      expect(described_class.new(profileable: person, url: "https://vimeo.com/123456789").tap(&:valid?).display_title).to eq("Vimeo video")
      expect(video("https://vimeo.com/123456789").display_title).to eq("Reel")
    end
  end

  describe "what its site said about it" do
    def details(**given) = VideoLinkDetails::Details.new(answered: true, found: true, plays_here: true, **given)

    it "keeps the name, picture, and length, and shows them" do
      clip = video("https://vimeo.com/123456789", title: nil)
      clip.take_details(details(title: "Stand-up reel 2026", poster_url: "https://i.vimeocdn.com/video/1_640.jpg", duration_seconds: 168))
      clip.save!

      expect(clip.reload.display_title).to eq("Stand-up reel 2026")
      expect(clip.poster_url).to eq("https://i.vimeocdn.com/video/1_640.jpg")
      expect(clip.length_text).to eq("2:48")
      expect(clip.site_and_length).to eq("Vimeo · 2:48")
      expect(clip.details_checked_at).to be_present
    end

    it "shows the name the performer gave before the site's own" do
      clip = video("https://vimeo.com/123456789")
      clip.take_details(details(title: "untitled_final_v3.mov"))

      expect(clip.display_title).to eq("Reel")
    end

    it "writes an hour and more with the hour, and nothing for no length" do
      expect(described_class.new(duration_seconds: 3727).length_text).to eq("1:02:07")
      expect(described_class.new(duration_seconds: 59).length_text).to eq("0:59")
      expect(described_class.new.length_text).to be_nil
      expect(video("https://vimeo.com/123456789").site_and_length).to eq("Vimeo")
    end

    it "shows a picture only from a video site's own picture address" do
      clip = video("https://vimeo.com/123456789").tap(&:save!)

      [ "https://evil.example/x.jpg", "http://i.vimeocdn.com/video/1.jpg", "javascript:alert(1)", "not a link" ].each do |address|
        clip.update_column(:poster_url, address)
        expect(clip.reload.poster_url).to be_nil, address
      end
    end

    it "is a link, not a player, once its site says it can't play elsewhere" do
      clip = video("https://vimeo.com/123456789")
      clip.take_details(VideoLinkDetails::Details.new(answered: true, found: true, plays_here: false))

      expect(clip.embed_src).to be_present
      expect(clip).not_to be_playable
    end

    it "keeps nothing from an answer that never came" do
      clip = video("https://vimeo.com/123456789")
      clip.take_details(VideoLinkDetails::Details.new(answered: false))

      expect(clip.details_checked_at).to be_nil
      expect(clip.plays_here).to be_nil
    end

    it "forgets it all when the link changes, and asks the new video's site later" do
      clip = video("https://vimeo.com/123456789")
      clip.take_details(details(title: "Old", poster_url: "https://i.vimeocdn.com/video/1.jpg", duration_seconds: 60))
      clip.save!

      expect { clip.update!(url: "https://vimeo.com/987654321") }.to have_enqueued_job(ProfileVideoDetailsJob).with(clip)
      expect(clip.reload).to have_attributes(found_title: nil, duration_seconds: nil, plays_here: nil, details_checked_at: nil)
      expect(clip.poster_url).to be_nil
    end

    it "asks later for a new video, but not for a site that can't be asked, and not when only its name changes" do
      expect { video("https://youtu.be/dQw4w9WgXcQ").save! }.to have_enqueued_job(ProfileVideoDetailsJob)
      expect { video("https://www.instagram.com/reel/C8abcDEF_-1/").save! }.not_to have_enqueued_job(ProfileVideoDetailsJob)
      expect { video("https://example.com/reel.mp4").save! }.not_to have_enqueued_job(ProfileVideoDetailsJob)

      clip = video("https://vimeo.com/123456789").tap(&:save!)
      expect { clip.update!(title: "New name") }.not_to have_enqueued_job(ProfileVideoDetailsJob)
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
      expect(video("https://www.youtube.com/channel/UCabcdefghijklmnopqrstuv").embed_html).to be_nil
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

  # Tim, 2026-12-21: an audition's unlisted Vimeo link said "Sorry".
  it "plays an unlisted Vimeo video with the key from its link" do
    video = described_class.new(url: "https://vimeo.com/1239953067/569a60a29f?share=copy")
    video.valid?
    expect(video.embed_src).to eq("https://player.vimeo.com/video/1239953067?h=569a60a29f")
    expect(video.embed_src(autoplay: true)).to eq("https://player.vimeo.com/video/1239953067?h=569a60a29f&autoplay=1")
    plain = described_class.new(url: "https://vimeo.com/123456").tap(&:valid?)
    expect(plain.embed_src).to eq("https://player.vimeo.com/video/123456")
  end
end
