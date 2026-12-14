# frozen_string_literal: true

require "rails_helper"

# The pages at cocoscout.com/<address>: a person's, a group's, and a
# production's, all in one run of addresses.
RSpec.describe "Public profiles", type: :request do
  describe "a person's videos" do
    let(:person) { create(:person, name: "Dana Morris", public_key: "danamorris") }

    it "plays a YouTube link in a player" do
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

      get public_profile_path("danamorris")

      expect(response).to have_http_status(:ok)
      expect(response.body.scan("<iframe").size).to eq(1)
      expect(response.body).to include('src="https://www.youtube.com/embed/dQw4w9WgXcQ"')
      expect(response.body).to include('href="https://www.youtube.com/watch?v=dQw4w9WgXcQ"')
    end

    # A row from before the link was checked properly, and a good address
    # whose id decodes to markup: neither puts anything of its own on the page.
    it "never prints markup carried in a link" do
      old = person.profile_videos.create!(title: "Old reel", url: "https://youtu.be/dQw4w9WgXcQ")
      old.update_column(:url, %(https://youtu.be/abc"></iframe><script>alert("old")</script>))
      person.profile_videos.create!(title: "New reel",
                                    url: "https://www.youtube.com/watch?v=abc%22%3E%3Cscript%3Ealert(%22new%22)%3C/script%3E")

      get public_profile_path("danamorris")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Old reel", "New reel")
      expect(response.body).not_to include("<iframe")
      expect(response.body).not_to include('alert("old")', 'alert("new")')
    end

    it "shows a group's video the same way" do
      group = create(:group, public_key: "thetroupe")
      group.profile_videos.create!(title: "Troupe reel", url: "https://vimeo.com/123456789")

      get public_profile_path("thetroupe")

      expect(response).to have_http_status(:ok)
      expect(response.body.scan("<iframe").size).to eq(1)
      expect(response.body).to include('src="https://player.vimeo.com/video/123456789"')
    end
  end
end
