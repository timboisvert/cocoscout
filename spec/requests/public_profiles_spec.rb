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

  # People, groups, and productions share cocoscout.com/<address>.
  describe "an address" do
    let(:password) { "Password123!" }
    let(:user) { create(:user, password: password) }
    let!(:person) { create(:person, name: "Dana Morris", public_key: "danamorris", user: user, email: user.email_address) }
    let!(:production) { create(:production, name: "The Big Show", public_key: "thebigshow") }

    it "can't be taken from a production by a person changing their own" do
      post handle_signin_path, params: { email_address: user.email_address, password: password }

      patch update_url_profile_path(person), params: { person: { public_key: "thebigshow" } }

      expect(person.reload.public_key).to eq("danamorris")
      follow_redirect!
      expect(response.body).to include("Public key has already been taken")

      get public_profile_path("thebigshow")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("The Big Show")
      expect(response.body).not_to include("Dana Morris")
    end

    it "still changes to one nobody holds" do
      post handle_signin_path, params: { email_address: user.email_address, password: password }

      patch update_url_profile_path(person), params: { person: { public_key: "dana-m" } }

      expect(person.reload.public_key).to eq("dana-m")
    end

    it "opens its current holder's page, never the page of someone who used to have it" do
      person.update!(public_key: "dana-m") # "danamorris" is now Dana's old address
      create(:production, name: "Dana Morris: The Musical", public_key: "danamorris")

      get public_profile_path("danamorris")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Dana Morris: The Musical")
    end

    it "sends an old address nobody holds now to where its owner moved" do
      person.update!(public_key: "dana-m")
      production.update_public_key("the-big-show")

      get public_profile_path("danamorris")
      expect(response).to redirect_to(public_profile_path("dana-m"))
      expect(response).to have_http_status(:moved_permanently)

      get public_profile_path("thebigshow")
      expect(response).to redirect_to(public_profile_path("the-big-show"))
    end

    it "is not found when nobody has ever had it" do
      get public_profile_path("nobody-here")

      expect(response).to have_http_status(:not_found)
    end
  end

  # A production's listing shows its talent pool as "Cast". A course's talent
  # pool is the people registered for it.
  describe "a production's cast" do
    let(:student) { create(:person, name: "Sam Student", public_key: "samstudent") }

    def listing_with(person, **attributes)
      production = create(:production, **attributes)
      production.talent_pool.talent_pool_memberships.create!(member: person)
      production
    end

    it "lists the talent pool of a production of the organization's own" do
      listing_with(student, name: "The Big Show", public_key: "thebigshow")

      get public_profile_path("thebigshow")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Cast", "Sam Student")
    end

    it "never lists the people registered for a course" do
      course = listing_with(student, name: "Card Magic for Beginners", public_key: "cardmagic", production_type: "course")

      get public_profile_path("cardmagic")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Card Magic for Beginners")
      expect(response.body).not_to include("Sam Student", "samstudent")
      expect(course.public_cast_members).to eq([])
    end

    # The page answers "not changed" to a browser holding a current copy. A
    # copy saved while students were listed must not count as current.
    it "doesn't count a copy saved before that as current" do
      course = listing_with(student, name: "Card Magic for Beginners", public_key: "cardmagic", production_type: "course")
      stamp_before = Digest::MD5.hexdigest([ course.id, course.public_profile_last_modified.to_i, course.show_cast_members,
                                             course.show_upcoming_events, course.public_profile_enabled ].join("-"))

      get public_profile_path("cardmagic"), headers: { "If-None-Match" => %(W/"#{stamp_before}") }
      expect(response).to have_http_status(:ok)

      get public_profile_path("cardmagic"), headers: { "If-None-Match" => response.headers["ETag"] }
      expect(response).to have_http_status(:not_modified)
    end
  end
end
