# frozen_string_literal: true

require "rails_helper"

# The pages at cocoscout.com/<address>: a person's and a
# production's, all in one run of addresses.
RSpec.describe "Public profiles", type: :request do
  describe "a person's videos" do
    let(:person) { create(:person, name: "Dana Morris", public_key: "danamorris") }

    # The page shows the video's picture until someone presses play, so it
    # carries the player's address and loads no player of its own.
    it "is ready to play a YouTube link in the page" do
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

      get public_profile_path("danamorris")

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<iframe")
      expect(response.body).to include('data-profile-reel-src-value="https://www.youtube.com/embed/dQw4w9WgXcQ?autoplay=1&amp;enablejsapi=1"')
      expect(response.body).to include('src="https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"')
      expect(response.body).to include("My reel")
    end

    it "offers each clip when there are several, and a button for a site with no player" do
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
      person.profile_videos.create!(title: "Hosting", url: "https://vimeo.com/123456789")
      person.profile_videos.create!(title: "Crowd work", url: "https://www.instagram.com/reel/C8abcDEF_-1/")
      person.profile_videos.create!(title: "On the news", url: "https://www.facebook.com/watch/?v=123456789")

      get public_profile_path("danamorris")

      page = Nokogiri::HTML(response.body)
      clips = page.css("[data-profile-reel-target='clip']")
      expect(clips.map { |clip| clip["data-name"] }).to eq([ "My reel", "Hosting", "Crowd work" ])
      expect(clips[1]["data-src"]).to eq("https://player.vimeo.com/video/123456789?autoplay=1")
      expect(clips.map { |clip| clip["data-tall"] }).to eq(%w[false false true])
      expect(clips.last["data-src"]).to eq("https://www.instagram.com/reel/C8abcDEF_-1/embed/")
      expect(page.at_css("a[href='https://www.facebook.com/watch/?v=123456789']").text).to include("On the news on facebook.com")
      expect(page.at_css("template[data-profile-reel-target='next']")).to be_present
      # As the screens drew it: the clip in the player is not in the list, and
      # the others stand beside the player as a picture with its name under it.
      expect(clips.map { |clip| clip["class"].split.include?("hidden") }).to eq([ true, false, false ])
      expect(page.at_css("[data-controller='profile-reel']")["data-clips"]).to eq("beside")
      expect(clips[1]["aria-label"]).to eq("Play Hosting")
    end

    it "puts the clips under the player once there are more than three of them" do
      5.times { |number| person.profile_videos.create!(title: "Clip #{number}", url: "https://vimeo.com/12345678#{number}") }

      get public_profile_path("danamorris")

      reel = Nokogiri::HTML(response.body).at_css("[data-controller='profile-reel']")
      expect(reel["data-clips"]).to eq("under")
      expect(reel["class"]).not_to include("lg:grid-cols")
      expect(reel.css("[data-profile-reel-target='clip']").size).to eq(5)
    end

    it "shows a video's length, and its site's name for it when the performer gave none" do
      clip = person.profile_videos.create!(url: "https://vimeo.com/123456789")
      clip.update_columns(found_title: "Stand-up reel 2026", duration_seconds: 168, poster_url: "https://i.vimeocdn.com/video/1_640.jpg", plays_here: true)

      get public_profile_path("danamorris")

      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-profile-reel-target='title']").text).to eq("Stand-up reel 2026")
      expect(page.at_css("[data-profile-reel-target='site']").text).to eq("Vimeo · 2:48")
      expect(response.body).to include('src="https://i.vimeocdn.com/video/1_640.jpg"')
      expect(page.at_css("template[data-profile-reel-target='next']")).to be_nil
    end

    it "shows a video its site won't let play elsewhere as a button to that site" do
      clip = person.profile_videos.create!(title: "Private reel", url: "https://vimeo.com/123456789")
      clip.update_columns(plays_here: false, details_checked_at: Time.current)

      get public_profile_path("danamorris")

      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-controller='profile-reel']")).to be_nil
      expect(page.at_css("a[href='https://vimeo.com/123456789']").text).to include("Private reel on Vimeo")
    end

    it "shows no videos when the person turned them off" do
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
      person.update!(videos_visible: false)

      get public_profile_path("danamorris")

      expect(response.body).not_to include("My reel", "profile-reel")
    end

    # A row from before the link was checked properly, and a good address
    # whose id decodes to markup: neither puts anything of its own on the
    # page. The first has no address left to link to, so it isn't shown; the
    # second is a button that opens the link as it was typed, escaped.
    it "never prints markup carried in a link" do
      old = person.profile_videos.create!(title: "Old reel", url: "https://youtu.be/dQw4w9WgXcQ")
      old.update_column(:url, %(https://youtu.be/abc"></iframe><script>alert("old")</script>))
      person.profile_videos.create!(title: "New reel",
                                    url: "https://www.youtube.com/watch?v=abc%22%3E%3Cscript%3Ealert(%22new%22)%3C/script%3E")

      get public_profile_path("danamorris")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New reel")
      expect(response.body).not_to include("Old reel", "<iframe", "profile-reel-src-value")
      expect(response.body).not_to include('alert("old")', 'alert("new")')
    end
  end

  # The page itself (the Profile refresh, 1.5.1).
  describe "a person's page" do
    let(:password) { "Password123!" }
    let(:user) { create(:user, password: password) }
    let(:org) { create(:organization, name: "Blue Room Theater") }
    let(:production) { create(:production, organization: org, name: "The Friday Showcase") }
    let(:person) do
      create(:person, name: "Dana Morris", public_key: "danamorris", user: user, email: user.email_address,
                      pronouns: "she/her", headline: "Comic and host", city: "Chicago",
                      bio: "Dana hosts the Friday showcase.")
    end

    def cast!(show, role_name: "Host")
      create(:show_person_role_assignment, show: show, assignable: person, role: create(:role, production: production, name: role_name))
      show.finalize_casting!
    end

    it "says who they are, what they do, and where, and is ready to be shared" do
      get public_profile_path(person.public_key)

      page = Nokogiri::HTML(response.body)
      expect(page.at_css("h1").text).to eq("Dana Morris")
      expect(page.at_css("[data-headline]").text).to eq("Comic and host · Chicago")
      expect(response.body).to include("she/her", "Dana hosts the Friday showcase.")
      expect(page.at_css("title").text).to include("Dana Morris · Comic and host · Chicago")
      expect(page.at_css("meta[property='og:title']")["content"]).to eq("Dana Morris · Comic and host · Chicago")
      expect(page.at_css("meta[name='description']")["content"]).to eq("Dana hosts the Friday showcase.")
      expect(page.at_css("link[rel='canonical']")["href"]).to end_with("/danamorris")
      expect(JSON.parse(page.at_css("script[type='application/ld+json']").text)).to include("@type" => "Person", "name" => "Dana Morris", "jobTitle" => "Comic and host")
      expect(page.at_css("[data-own-page]")).to be_nil
      expect(response.headers["Cache-Control"].to_s).not_to include("public")
    end

    it "has no headline line, and no empty sections, for someone who filled in almost nothing" do
      create(:person, name: "Sam Blank", public_key: "samblank", pronouns: "they/them")

      get public_profile_path("samblank")

      page = Nokogiri::HTML(response.body)
      expect(response).to have_http_status(:ok)
      expect(page.at_css("h1").text).to eq("Sam Blank")
      expect(page.at_css("[data-headline]")).to be_nil
      expect(page.css("section[id]").map { |section| section["id"] }).to be_empty
    end

    describe "what a profile already held before the page was made new" do
      def resume!(name, primary: false)
        person.profile_resumes.new(name: name, is_primary: primary).tap do |resume|
          resume.file.attach(io: StringIO.new("%PDF-1.4 #{name}"), filename: "#{name}.pdf", content_type: "application/pdf")
          resume.save!
        end
      end

      # The résumé the profile makes (ProfileResumePdf) stands in for a file
      # the performer never uploaded; a file they did upload stays theirs.
      describe "the résumé the profile makes" do
        let(:password) { "Password123!" }

        def button
          Nokogiri::HTML(response.body).css("a").find { |link| link.text.strip == "View résumé" }
        end

        # Tim, 2026-12-15 (screens 72 to 74): no button for a page with three skills on it.
        it "is what View résumé gives with no file, once it has three credits or training entries on it" do
          person.profile_skills.create!(category: "comedy_styles", skill_name: "Improv")
          person.performance_credits.create!(title: "Late Lineup", role: "Featured comic", year_start: 2025)
          person.performance_credits.create!(title: "Early Lineup", role: "Host", year_start: 2024)
          get public_profile_path("danamorris")
          expect(button).to be_nil

          # Its address still opens it, for the performer and for anyone who kept it.
          get public_profile_resume_path("danamorris")
          expect(response).to have_http_status(:ok)

          person.training_credits.create!(institution: "Conservatory", year_start: 2022)
          get public_profile_path("danamorris")
          expect(button["href"]).to eq(public_profile_resume_path("danamorris"))

          get public_profile_resume_path("danamorris")
          expect(response).to have_http_status(:ok)
          expect(response.media_type).to eq("application/pdf")
          expect(response.headers["Content-Disposition"]).to include("inline", "dana-morris-resume.pdf")
          expect(response.body).to start_with("%PDF")
        end

        it "leaves the button to the performer's own file when they have one" do
          person.performance_credits.create!(title: "Late Lineup", role: "Featured comic", year_start: 2025)
          resume!("Theatrical", primary: true)

          get public_profile_path("danamorris")

          expect(button["href"]).to include("/rails/active_storage/")
        end

        it "is not offered with nothing to put on it, or when résumés are kept off the public profile" do
          get public_profile_path("danamorris")
          expect(button).to be_nil
          get public_profile_resume_path("danamorris")
          expect(response).to have_http_status(:not_found)

          3.times { |n| person.performance_credits.create!(title: "Lineup #{n}", role: "Featured comic", year_start: 2025) }
          person.update!(resumes_visible: false)
          get public_profile_path("danamorris")
          expect(button).to be_nil
          get public_profile_resume_path("danamorris")
          expect(response).to have_http_status(:not_found)
        end

        it "is closed with the public profile, except to the performer" do
          user = create(:user, password: password)
          person.update!(user: user, public_profile_enabled: false)
          person.performance_credits.create!(title: "Late Lineup", role: "Featured comic", year_start: 2025)

          get public_profile_resume_path("danamorris")
          expect(response).to have_http_status(:not_found)

          post handle_signin_path, params: { email_address: user.email_address, password: password }
          get public_profile_resume_path("danamorris")
          expect(response).to have_http_status(:ok)
          expect(response.media_type).to eq("application/pdf")
        end

        it "follows a performer to their new address" do
          person.performance_credits.create!(title: "Late Lineup", role: "Featured comic", year_start: 2025)
          person.update!(old_keys: [ "danam" ].to_json)

          get public_profile_resume_path("danam")

          expect(response).to redirect_to(public_profile_resume_path("danamorris"))
        end
      end

      it "keeps every résumé: the main one on the button, and the others by name" do
        resume!("Commercial")
        resume!("Theatrical", primary: true)

        get public_profile_path(person.public_key)

        page = Nokogiri::HTML(response.body)
        expect(page.css("a").map { |link| link.text.strip }).to include("View résumé")
        expect(page.at_css("[data-more-resumes]").css("a").map(&:text)).to eq([ "Commercial" ])
        # Tim, 2026-12-18: a résumé opens to be read; nobody has to download it to see it.
        opens = page.css("a").select { |link| link.text.strip == "View résumé" } + page.at_css("[data-more-resumes]").css("a").to_a
        expect(opens.size).to eq(2)
        expect(opens.map { |link| link["target"] }).to all(eq("_blank"))
        expect(opens.map { |link| link["href"] }).to all(include("disposition=inline"))
        # It opens in a window over the profile; the link's own address is the new tab.
        expect(opens.map { |link| link["data-modal-id"] }).to all(eq("resume-window"))
        expect(opens.map { |link| link["data-resume-window-title-value"] }).to eq([ "Résumé", "Commercial" ])
        expect(page.at_css("#resume-window [data-resume-frame]")).to be_present
        expect(page.at_css("#resume-window a[data-resume-open]").text.squish).to eq("Open in a new tab")
      end

      it "has no list of more résumés for someone with one" do
        resume!("Theatrical")

        get public_profile_path(person.public_key)

        expect(response.body).to include("View résumé")
        expect(Nokogiri::HTML(response.body).at_css("[data-more-resumes]")).to be_nil
      end

      it "has no résumé window on a profile with no résumé" do
        get public_profile_path(person.public_key)

        expect(Nokogiri::HTML(response.body).at_css("#resume-window")).to be_nil
      end

      it "lists credits written before \"With\" was asked for with no empty column" do
        section = person.performance_sections.create!(name: "Stand-up", position: 0)
        section.performance_credits.create!(profileable: person, title: "Late Night Laughs", role: "Host", year_start: 2024)
        2.times { |n| section.performance_credits.create!(profileable: person, title: "Early Laughs #{n + 1}", role: "Host", year_start: 2023) }

        get public_profile_path(person.public_key)
        headings = Nokogiri::HTML(response.body).css("section#credits th").map(&:text)
        expect(headings).to eq(%w[Year Show Role])
        expect(response.body).to include("Late Night Laughs", "Host", "2024")

        section.performance_credits.first.update!(location: "Blue Room Theater")
        get public_profile_path(person.public_key)
        expect(Nokogiri::HTML(response.body).css("section#credits th").map(&:text)).to eq(%w[Year Show Role With])
        expect(response.body).to include("Blue Room Theater")
      end
    end

    describe "a visitor making a page of their own from it" do
      # Tim, 2026-12-14: nothing above the performer. 2026-12-15: the line at the bottom says it is free.
      it "has no bar above the performer, and one line at the bottom: free pages for performers, and Create yours" do
        get public_profile_path(person.public_key)

        page = Nokogiri::HTML(response.body)
        expect(page.at_css("header")).to be_nil
        expect(page.at_css("nav")).to be_nil
        expect(page.css("footer").map { |line| line.text.squish }).to eq([ "Free CocoScout pages for performers Create yours" ])
        link = page.at_css("footer a")
        expect(link["href"]).to eq(performers_path(intent: "page", from: "danamorris"))

        # Opening it remembers whose profile brought the visitor.
        get link["href"]
        expect(response).to have_http_status(:ok)
        expect(session[:signup_intent]).to eq("page")
        expect(session[:signup_from_page]).to eq(person.id)
      end

      it "says whose page brought them, makes the account, and lands them on their own page" do
        get signup_path(intent: "page", from: person.public_key)
        follow_redirect!
        expect(response.body).to include("Make your page", "You are making a page like", "Dana Morris’s")

        complete_signup("alex@example.com", first_name: "Alex", last_name: "Rivera")

        expect(response).to redirect_to(profile_path)
        alex = User.find_by!(email_address: "alex@example.com").person
        expect(alex.signed_up_from_person_id).to eq(person.id)
        follow_redirect!
        expect(response).to have_http_status(:ok)
      end

      it "names nobody for a page that is turned off or an address that is nobody's, and still makes their page" do
        person.update!(public_profile_enabled: false)
        get signup_path(intent: "page", from: "danamorris")
        follow_redirect!
        expect(response.body).to include("Make your page")
        expect(response.body).not_to include("Dana Morris")

        get signup_path(intent: "page", from: "no-such-page")
        follow_redirect!
        complete_signup("alex@example.com", first_name: "Alex", last_name: "Rivera")

        expect(response).to redirect_to(profile_path)
        expect(User.find_by!(email_address: "alex@example.com").person.signed_up_from_person_id).to be_nil
      end

      it "leaves the ordinary sign-in screen as it was" do
        get signin_path

        expect(response.body).to include("Sign in or create an account")
        expect(response.body).not_to include("Make your page")
      end
    end

    it "never shows the email address or phone, and has a Contact button until the person switches it off" do
      person.update!(phone: "3125550142")

      get public_profile_path(person.public_key)
      expect(response.body).to include("Contact Dana")
      expect(response.body).not_to include(person.email, "3125550142", "mailto:", "tel:")

      person.update!(contact_button: false)
      get public_profile_path(person.public_key)
      expect(response.body).not_to include("Contact Dana")
    end

    it "lists the dates they are cast in, with a ticket button for a date on sale" do
      TicketingProfile.for(org).update!(enabled: true, slug: "blueroom")
      show = create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 20), public_profile_visible: true)
      listing = TicketListing.create!(show: show, status: "on_sale")
      listing.ticket_tiers.create!(name: "General", price_cents: 1_500, quantity: 40)
      cast!(show)
      unannounced = create(:show, production: production, date_and_time: 9.days.from_now, public_profile_visible: true)
      create(:show_person_role_assignment, show: unannounced, assignable: person, role: create(:role, production: production, name: "Comic"))

      get public_profile_path(person.public_key)

      page = Nokogiri::HTML(response.body)
      cards = page.css("[data-coming-date]")
      expect(cards.map { |card| card["data-coming-date"] }).to eq([ "show-#{show.id}" ])
      expect(cards.first.text).to include("The Friday Showcase", "Host")
      expect(cards.first.at_css("a").text).to include("Tickets from $")
      expect(page.at_css("section#shows")).to be_present
    end

    it "says a date is sold somewhere else, and lists none once the person turns dates off" do
      production.update!(tickets_mode: "elsewhere", tickets_url: "https://www.eventbrite.com/e/123")
      cast!(create(:show, production: production, date_and_time: 5.days.from_now, public_profile_visible: true))

      get public_profile_path(person.public_key)
      link = Nokogiri::HTML(response.body).at_css("[data-coming-date] a")
      expect(link.text).to include("Tickets on Eventbrite")
      expect(link["href"]).to eq("https://www.eventbrite.com/e/123")

      person.update!(coming_dates_visible: false)
      get public_profile_path(person.public_key)
      expect(response.body).not_to include("data-coming-date", "Upcoming shows")
    end

    it "lists credits by section, training, and skills, each only while it is shown" do
      section = person.performance_sections.create!(name: "Stand-up", position: 0)
      person.performance_credits.create!(performance_section: section, title: "Late Lineup", role: "Featured comic",
                                         location: "Blue Room Theater", year_start: 2025)
      person.training_credits.create!(institution: "Lakeshore Improv School", program: "Conservatory", year_start: 2022, year_end: 2024)
      person.profile_skills.create!(category: "comedy_styles", skill_name: "Crowd Work")

      get public_profile_path(person.public_key)
      expect(response.body).to include("Stand-up", "Late Lineup", "Featured comic", "Blue Room Theater", "Conservatory", "Lakeshore Improv School", "Crowd Work")

      person.update!(performance_credits_visible: false, training_credits_visible: false, profile_skills_visible: false)
      get public_profile_path(person.public_key)
      expect(response.body).not_to include("Late Lineup", "Conservatory", "Crowd Work")
    end

    it "shows the way to the editor only to the person whose page it is" do
      post handle_signin_path, params: { email_address: user.email_address, password: password }

      get public_profile_path(person.public_key)
      # The editor of this very profile, which need not be the account's main one.
      expect(Nokogiri::HTML(response.body).at_css("[data-own-page] a")["href"]).to eq(edit_profile_path(person))

      create(:person, name: "Someone Else", public_key: "someoneelse", headline: "Juggler")
      get public_profile_path("someoneelse")
      expect(response.body).not_to include("data-own-page")
    end
  end

  # People and productions share cocoscout.com/<address> (a group's address is kept, with no page).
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
