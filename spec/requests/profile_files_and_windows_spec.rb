# frozen_string_literal: true

require "rails_helper"

# Headshots, résumés, and the windows My Profile opens, rebuilt on 2026-12-14
# after each was tried in a real browser (Tim: "check them as well", and
# "consistent little dot things, dot menus"). They were the last of the old
# kind: "Edit" and "Remove" as words, buttons that showed only under a
# mouse, and windows with no pink header. What the browser run found is
# here too: Training's save left the section, and an empty name gave two
# sentences.
RSpec.describe "My Profile's headshots, résumés, and windows", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def page = Nokogiri::HTML(response.body)

  def items(menu_id) = page.at_css("##{menu_id}-sheet").css("[role='menuitem']").map { |item| item.text.squish }

  def resume(name, position:, primary: false)
    person.profile_resumes.new(name: name, position: position, is_primary: primary).tap do |file|
      file.file.attach(io: File.open(Rails.root.join("spec/fixtures/files/test_document.pdf")), filename: "#{name.parameterize}.pdf", content_type: "application/pdf")
      file.save!
    end
  end

  describe "an IMDb link" do
    it "is a kind of its own, saved from the address they paste, and shown by name on the public profile" do
      patch update_profile_path(person), headers: { "Accept" => "text/vnd.turbo-stream.html" },
            params: { person: { socials_attributes: { "0" => { platform: "imdb", handle: "https://www.imdb.com/name/nm0000151/?ref_=nv_sr_1" } } } }
      link = person.reload.socials.sole
      expect([ link.platform, link.handle ]).to eq(%w[imdb nm0000151])

      get profile_section_path("links")
      expect(page.css("#profile-add-link select option").map(&:text)).to eq(%w[Instagram TikTok X Facebook YouTube LinkedIn IMDb Website Other])
      row = page.at_css("[data-social-row]")
      expect(row.text.squish).to include("IMDb imdb.com/name/nm0000151")
      # Edit opens holding the address, as they would paste it.
      expect(row.at_css("[data-social-handle]")["data-social-handle"]).to eq("imdb.com/name/nm0000151")

      get "/danamorris"
      shown = page.css("a").find { |a| a["href"] == "https://imdb.com/name/nm0000151" }
      expect(shown.text.squish).to eq("IMDb")
      expect(JSON.parse(page.at_css("script[type='application/ld+json']").text)["sameAs"]).to eq([ "https://imdb.com/name/nm0000151" ])
    end
  end

  describe "headshots" do
    let!(:main) { create(:profile_headshot, :primary, :with_image, profileable: person, position: 0) }
    let!(:other) { create(:profile_headshot, :with_image, profileable: person, position: 1) }

    before { get profile_section_path("headshots") }

    it "gives every photo one dot menu, shown at every size, and no button of words" do
      tiles = page.css("#headshots [data-headshot]")
      expect(tiles.map { |tile| tile["data-main"] }).to eq(%w[true false])
      expect(tiles.first.at_css("[data-main-badge]").text).to eq("Main")
      expect(items("headshot-#{main.id}-actions")).to eq([ "Move it in its frame", "Remove headshot" ])
      expect(items("headshot-#{other.id}-actions")).to eq([ "Move it in its frame", "Make this the main headshot", "Remove headshot" ])
      tiles.each do |tile|
        button = tile.at_css("[data-row-actions] button[aria-haspopup='menu']")
        expect(button["aria-label"]).to start_with("Actions for ")
        expect(([ button ] + button.ancestors.to_a).flat_map { |node| node["class"].to_s.split }.grep(/opacity-0|\Ahidden\z/)).to be_empty
      end
      expect(page.at_css("#headshots").text).not_to match(/Set as Primary|Primary/)
    end

    it "offers only the kinds of photo it keeps" do
      expect(page.at_css("#headshot-file-input")["accept"]).to eq(".jpg,.jpeg,.png")
      expect(page.at_css("#headshots [data-profile-headshots-target='add']").text.squish).to eq("Add a headshot")
    end

    it "keeps each photo's forms out of any other form" do
      expect(page.css("#headshots form form")).to be_empty
      expect(page.at_css("form#headshot-#{other.id}-main")["action"]).to eq(set_primary_headshot_path(other))
    end

    it "removes a photo through its own form" do
      patch update_profile_path(person), params: { person: { profile_headshots_attributes: { "0" => { id: other.id, _destroy: "1" } } } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(person.reload.profile_headshots.pluck(:id)).to eq([ main.id ])
      expect(response.body).to include('target="headshots"')
    end
  end

  describe "résumés" do
    let!(:first) { resume("Performance résumé", position: 0) }
    let!(:second) { resume("Commercial résumé", position: 1) }

    it "lists each file as a row with one dot menu, in the order the public profile reads them" do
      get profile_section_path("resumes")

      rows = page.css("#resumes [data-resume-row]")
      expect(rows.map { |row| row.at_css("[data-row-title]").text }).to eq([ "Performance résumé", "Commercial résumé" ])
      expect(rows.first.text.squish).to include("The one Download résumé gives")
      expect(items("resume-#{first.id}-actions")).to eq([ "Rename", "Remove résumé" ])
      expect(items("resume-#{second.id}-actions")).to eq([ "Move to the top", "Rename", "Remove résumé" ])
      expect(page.css("#resumes form form")).to be_empty
      expect(page.at_css("#resumes").css("button").map { |button| button.text.squish }).not_to include("Edit", "Remove")
    end

    it "lists a file marked as the main one first, as the public profile does" do
      second.update_columns(is_primary: true)

      get profile_section_path("resumes")

      expect(page.css("#resumes [data-resume-row] [data-row-title]").map(&:text)).to eq([ "Commercial résumé", "Performance résumé" ])
    end

    it "moves a file to the top, and from then on the order is the one shown" do
      first.update_columns(is_primary: true)
      get profile_section_path("resumes")
      fields = page.css("form#resume-#{second.id}-top input[type='hidden']").reject { |field| field["name"].in?(%w[_method authenticity_token]) }
      sent = Rack::Utils.parse_nested_query(fields.map { |field| "#{CGI.escape(field['name'])}=#{CGI.escape(field['value'])}" }.join("&"))

      patch update_profile_path(person), params: sent, headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(person.reload.profile_resumes.reorder(:position).pluck(:name, :is_primary)).to eq([ [ "Commercial résumé", false ], [ "Performance résumé", false ] ])
    end

    it "adds, and renames, in a window with the pink header" do
      get profile_section_path("resumes")

      %w[resume-add resume-rename].each do |id|
        sheet = page.at_css("##{id}[data-sheet]")
        expect(sheet.at_css("h3").parent.parent["class"]).to include("from-pink-500")
      end
      expect(page.at_css("#resume-add h3").text).to eq("Add a résumé")
      expect(page.at_css("#resume-add").css("button").map { |button| button.text.squish }.reject(&:empty?)).to eq([ "Cancel", "Add résumé" ])
      expect(page.at_css("#resume-add-form")["enctype"]).to eq("multipart/form-data")
    end

    it "renames a file" do
      patch update_profile_path(person), params: { person: { profile_resumes_attributes: { "0" => { id: second.id, name: "Film and TV résumé" } } } },
                                         headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(second.reload.name).to eq("Film and TV résumé")
      expect(response.body).to include('target="resumes"')
    end
  end

  describe "the windows" do
    before { get profile_path }

    it "are the shared window, with the pink header, a close button, and Cancel beside the one pink button" do
      { "profile-change-address" => "Change address", "profile-share" => "Share your profile", "profile-add-link" => "Add a link", "profile-edit-link" => "Edit link" }.each do |id, title|
        sheet = page.at_css("##{id}[data-sheet]")
        expect(sheet.at_css("h3").text).to eq(title)
        expect(sheet.at_css("h3").parent.parent["class"]).to include("from-pink-500")
        expect(sheet.at_css("button[aria-label='Close']")).to be_present
      end
      expect(page.at_css("#profile-add-link").css("button").map { |button| button.text.squish }.reject(&:empty?)).to eq([ "Cancel", "Add link" ])
      expect(response.body).not_to match(%r{Add Social Media/Link|Username/Handle|Change Public Profile URL|Check Availability})
    end

    it "give every field a label that is its own" do
      ids = page.css("[id]").map { |node| node["id"] }
      expect(ids.tally.select { |_, count| count > 1 }).to be_empty
      expect(page.at_css("label[for='profile-new-address']").text).to eq("New address")
      expect(page.at_css("#profile-change-address").text).to include("An address can be changed once a year.")
    end

    it "has the email address window where the email address is" do
      get profile_section_path("about")

      sheet = page.at_css("#profile-change-email[data-sheet]")
      expect(sheet.at_css("h3").text).to eq("Change email address")
      expect(sheet.at_css("#profile-new-email")["value"]).to eq(person.email)
      expect(page.css("[id]").map { |node| node["id"] }.tally.select { |_, count| count > 1 }).to be_empty
    end
  end

  describe "changing the address and the email address" do
    it "changes the address and says so on the Overview" do
      patch update_url_profile_path(person), params: { person: { public_key: "dana-morris-comedy" } }

      expect(response).to redirect_to(profile_path)
      expect(flash[:notice]).to eq("Your public profile's address is changed.")
      expect(person.reload.public_key).to eq("dana-morris-comedy")
    end

    it "refuses a second change within the year, in words" do
      person.update_columns(public_key_changed_at: 2.days.ago)

      patch update_url_profile_path(person), params: { person: { public_key: "dana-morris-comedy" } }

      expect(flash[:notice]).to eq("Your address was changed too recently to change it again.")
      expect(person.reload.public_key).to eq("danamorris")
    end

    it "changes the email address and goes back to About you" do
      patch update_email_profile_path(person), params: { person: { email: "dana.new@example.com" } }

      expect(response).to redirect_to(profile_section_path("about"))
      expect(flash[:notice]).to eq("Your email address is changed.")
    end
  end

  describe "what the browser run found" do
    it "keeps Training's form inside the section a save redraws" do
      get profile_section_path("training")

      expect(page.at_css("#training > form#training-form")).to be_present
      expect(page.at_css("#training").ancestors("form")).to be_empty
    end

    it "says one sentence about an empty name" do
      patch update_profile_path(person), params: { person: { name: "" } }, headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(Nokogiri::HTML(response.body).text.squish).to include("can't be blank")
      expect(response.body).not_to include("too short")
    end
  end
end
