# frozen_string_literal: true

require "rails_helper"

# The Reel and clips section of the profile editor (the screen Tim approved names it so). A video is a link: the editor asks
# its site what it is when the link is pasted, and lists the videos by their
# pictures, never by loading every player.
RSpec.describe "Editing a profile's videos", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address) }

  def sign_in! = post(handle_signin_path, params: { email_address: user.email_address, password: "Password123!" })

  def site_answers(status, body = "")
    allow(VideoLinkDetails).to receive(:fetch).and_return([ status, body.is_a?(String) ? body : body.to_json ])
  end

  describe "what a pasted link is" do
    before { sign_in! }

    it "gives the video's name, picture, and length from its site" do
      site_answers(200, { title: "Stand-up reel 2026", thumbnail_url: "https://i.vimeocdn.com/video/1_640.jpg", duration: 168 })

      post profile_video_details_path, params: { url: " https://vimeo.com/123456789 " }, as: :json

      expect(response.parsed_body).to include("ok" => true, "site" => "Vimeo", "title" => "Stand-up reel 2026", "length" => "2:48",
                                              "poster_url" => "https://i.vimeocdn.com/video/1_640.jpg", "plays_here" => true, "note" => nil)
    end

    it "says a private video will be a button, and a missing one wasn't found" do
      site_answers(403)
      post profile_video_details_path, params: { url: "https://vimeo.com/123456789" }, as: :json
      expect(response.parsed_body).to include("ok" => true, "plays_here" => false)
      expect(response.parsed_body["note"]).to include("private", "a button that opens it on Vimeo")

      site_answers(404)
      post profile_video_details_path, params: { url: "https://vimeo.com/1" }, as: :json
      expect(response.parsed_body).to include("ok" => false)
      expect(response.parsed_body["problem"]).to include("couldn’t find a video")
    end

    it "takes a link to a site with no player, and one whose site can't be reached, and refuses what isn't a link" do
      allow(VideoLinkDetails).to receive(:fetch)
      post profile_video_details_path, params: { url: "https://www.facebook.com/watch/?v=1" }, as: :json
      expect(response.parsed_body).to include("ok" => true, "site" => "facebook.com", "plays_here" => false)
      expect(VideoLinkDetails).not_to have_received(:fetch)

      site_answers(503)
      post profile_video_details_path, params: { url: "https://youtu.be/dQw4w9WgXcQ" }, as: :json
      expect(response.parsed_body).to include("ok" => true, "site" => "YouTube", "title" => nil, "plays_here" => true,
                                              "poster_url" => "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")

      post profile_video_details_path, params: { url: "javascript:alert(1)" }, as: :json
      expect(response.parsed_body).to include("ok" => false)
      post profile_video_details_path, params: { url: "" }, as: :json
      expect(response.parsed_body).to include("ok" => false)
    end

    it "changes nothing" do
      site_answers(200, { title: "Reel" })

      expect { post profile_video_details_path, params: { url: "https://vimeo.com/123456789" }, as: :json }.not_to change(ProfileVideo, :count)
    end
  end

  it "asks nobody who isn't signed in" do
    allow(VideoLinkDetails).to receive(:fetch)

    post profile_video_details_path, params: { url: "https://vimeo.com/123456789" }, as: :json

    expect(response).not_to have_http_status(:ok)
    expect(VideoLinkDetails).not_to have_received(:fetch)
  end

  describe "the section" do
    before { sign_in! }

    it "lists videos by picture and name, marks the first as the reel, and loads no player" do
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
      clip = person.profile_videos.create!(url: "https://vimeo.com/123456789")
      clip.update_columns(found_title: "Hosting", duration_seconds: 75, plays_here: true)
      person.profile_videos.create!(title: "On the news", url: "https://www.facebook.com/watch/?v=1")

      get profile_section_path("videos")

      section = Nokogiri::HTML(response.body).at_css("#videos")
      rows = section.css("[data-profile-videos-target='row']")
      expect(section.css("iframe")).to be_empty
      expect(rows.size).to eq(3)
      expect(rows[0].text).to include("My reel", "Your reel", "YouTube")
      expect(rows[0].at_css("img")["src"]).to eq("https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
      expect(rows[1].text).to include("Hosting", "Vimeo · 1:15")
      expect(rows[1].text).not_to include("Your reel")
      expect(rows[2].text).to include("can’t play in your profile", "opens it on facebook.com")
      expect(section["data-profile-videos-details-url-value"]).to eq(profile_video_details_path)
      # As the screen drew it: what the first video leads, what happens to a
      # link that can't play, and the reel as a visitor sees it, its other
      # clips under the player.
      expect(section.text.squish).to include("The first one is your reel: it leads your public profile, your profile card, and what a producer sees at an audition.")
      # Dragging is said where there is a mouse, and the row's menu where there is none.
      order = section.at_css("[data-order-by-menu]")
      expect(order.text).to eq("To change the order, open a video’s menu.")
      expect(order["class"]).to eq("sm:pointer-fine:hidden")
      expect(order.previous_element.text).to eq("Drag to change the order.")
      expect(order.previous_element["class"]).to eq("hidden sm:pointer-fine:inline")
      expect(section.at_css("h1, h2").text.squish).to eq("Reel and clips")
      expect(section.at_css("[data-cant-play-here]").text).to include("When a link can’t play here", "On your public profile it is a button that opens the site.")
      preview = section.at_css("[data-reel-preview]")
      expect(preview.text).to include("On your public profile, as a visitor sees it", "Reel")
      expect(preview.at_css("[data-controller='profile-reel']")["data-clips"]).to eq("under")
      expect(preview.css("[data-profile-reel-target='clip']").map { |one| [ one["data-name"], one["class"].split.include?("hidden") ] })
        .to eq([ [ "My reel", true ], [ "Hosting", false ] ])
    end

    # Tim, 2026-12-14: no line of text buttons on a row, then "Dot menu
    # everywhere". A row ends in one dot menu that names what it can do, on a
    # computer and a phone alike; with a mouse it is also dragged by its grip.
    it "gives each row a grip and one dot menu at every size, with no pencil, no X, and no line of text buttons" do
      3.times { |n| person.profile_videos.create!(title: "Clip #{n + 1}", url: "https://vimeo.com/10000000#{n}") }

      get profile_section_path("videos")

      section = Nokogiri::HTML(response.body).at_css("#videos")
      list = section.at_css("[data-profile-videos-target='list']")
      rows = section.css("[data-profile-videos-target='row']")
      expect(list["data-controller"]).to eq("reorderable")
      expect(list["data-reorderable-handle-value"]).to eq(".video-drag-handle")
      expect(rows.map { |row| row["data-position"] }).to eq(%w[0 1 2])

      row = rows[1]
      grip = row.at_css(".video-drag-handle")
      expect(grip["class"]).to include("hidden", "sm:pointer-fine:flex")
      expect(grip["aria-label"]).to include("Clip 2", "arrow keys")
      expect(grip["data-action"]).to include("keydown.up->profile-videos#moveUp", "keydown.down->profile-videos#moveDown")
      expect(row.css("button[aria-label='Rename'], button[aria-label='Remove']")).to be_empty
      expect(row.css("[data-row-actions] [data-dropdown-target='menu'] [role='menuitem']").map { |item| [ item.text.squish, item["data-action"] ] }.last(2))
        .to eq([ [ "Rename", "click->menu-item#close profile-videos#editName" ], [ "Remove", "click->menu-item#close profile-videos#remove" ] ])
      expect(row.at_css("[data-row-actions]").css("button").map { |button| button.text.squish }.reject(&:empty?) - [ "Make this your reel", "Move up", "Move down", "Rename", "Remove" ]).to be_empty

      menu = ->(at) { rows[at].at_css("#video-#{person.profile_videos.order(:position, :id)[at].id}-actions-sheet").css("[role='menuitem']").map { |item| item.text.squish } }
      expect(menu.call(0)).to eq([ "Move down", "Rename", "Remove" ])
      expect(menu.call(1)).to eq([ "Make this your reel", "Move up", "Move down", "Rename", "Remove" ])
      expect(menu.call(2)).to eq([ "Make this your reel", "Move up", "Rename", "Remove" ])
      expect(row.css("[role='menuitem']").map(&:name).uniq).to eq([ "button" ])
      expect(row.css("form")).to be_empty
      expect(row.at_css("[data-row-actions] > div")["class"].to_s).not_to include("hidden")
    end

    it "asks the sites of videos never asked about, when their owner opens the editor" do
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
      asked = person.profile_videos.create!(title: "Asked", url: "https://vimeo.com/123456789")
      asked.update_column(:details_checked_at, 1.day.ago)
      person.profile_videos.create!(title: "No site to ask", url: "https://www.instagram.com/reel/C8abcDEF_-1/")
      clear_enqueued_jobs

      expect { get profile_path }.to have_enqueued_job(ProfileVideoDetailsJob).exactly(:once)
    end

    it "adds a video with no name, keeps what was found when its link was pasted, and puts it last" do
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      site_answers(200, { title: "Stand-up reel 2026", thumbnail_url: "https://i.vimeocdn.com/video/1_640.jpg", duration: 168 })
      post profile_video_details_path, params: { url: "https://vimeo.com/123456789" }, as: :json

      patch update_profile_path(person), params: { person: { profile_videos_attributes: { "170" => { title: "", url: "https://vimeo.com/123456789", position: 1 } } } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }

      added = person.profile_videos.reload.last
      expect(added).to have_attributes(title: "", found_title: "Stand-up reel 2026", duration_seconds: 168, position: 1)
      expect(added.details_checked_at).to be_present
      expect(response.body).to include("Stand-up reel 2026", "Vimeo · 2:48")
    end

    it "reorders, renames, and removes through the same form" do
      first = person.profile_videos.create!(title: "First", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
      second = person.profile_videos.create!(title: "Second", url: "https://vimeo.com/123456789")
      third = person.profile_videos.create!(title: "Third", url: "https://vimeo.com/987654321")

      patch update_profile_path(person), params: { person: { profile_videos_attributes: {
        "0" => { id: second.id, title: "My reel", position: 0 },
        "1" => { id: first.id, position: 1 },
        "2" => { id: third.id, _destroy: "1" }
      } } }, headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(person.profile_videos.reload.map(&:title)).to eq([ "My reel", "First" ])
    end
  end
end
