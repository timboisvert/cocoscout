# frozen_string_literal: true

require "rails_helper"

# Newsletters, Templates and Your look (the redesign's pages 22 to 24): an
# organization's own templates and the starters, starting an email from one,
# saving an email as one, and the look every email wears.
RSpec.describe "Newsletter templates", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner").tap { |p| owner.update!(default_person: p) } }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner, time_zone: "Central Time (US & Canada)") }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let(:now) { Time.zone.local(2026, 12, 7, 10) }

  def sign_in(user, organization = org)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    post set_organization_path(id: organization.id)
  end

  def page = Nokogiri::HTML(response.body)
  def cards = page.css("[data-template-card]").map { |card| card["data-template-card"] }

  around { |example| travel_to(now) { example.run } }
  before { sign_in(owner) }

  describe "the Templates page" do
    it "gives the organization its own Monthly lineup the first time, and shows the starters it hasn't made its own" do
      expect { get manage_newsletter_templates_path }.to change { org.newsletter_templates.count }.from(0).to(1)
      expect(response).to have_http_status(:ok)
      lineup = org.newsletter_templates.sole
      expect(lineup).to have_attributes(name: "Monthly lineup", starter_key: "monthly_lineup")
      expect(lineup).to be_fills_itself

      # Its own first, then the five starters; the starter it holds is left off.
      expect(cards).to eq([ "template-#{lineup.id}" ] + %w[one_show last_chance just_added thank_you plain_letter].map { |key| "starter-#{key}" })
      expect(page.css("a").map { |a| a.text.squish } & [ "All 6", "Yours 1", "Starters 5" ]).to eq([ "All 6", "Yours 1", "Starters 5" ])
      card = page.at_css("[data-template-card='template-#{lineup.id}']")
      expect(card.text.squish).to include("Monthly lineup", "Fills itself", "Yours", "Use", "Change")
      expect(card.text).not_to include("Starter")
      starter = page.at_css("[data-template-card='starter-one_show']")
      expect(starter.text.squish).to include("One show", "Starter", "Use", "Make it yours")
      expect(response.body).to include("Your look", "Change your look", "New template")

      # Opening it again makes nothing more.
      expect { get manage_newsletter_templates_path }.not_to(change { org.newsletter_templates.count })
    end

    it "never makes a deleted one again, and brings its starter back" do
      get manage_newsletter_templates_path
      lineup = org.newsletter_templates.sole
      delete manage_newsletter_template_path(lineup)
      expect(response).to redirect_to(manage_newsletter_templates_path)
      expect(flash[:notice]).to eq("Monthly lineup was deleted.")

      expect { get manage_newsletter_templates_path }.not_to(change { org.newsletter_templates.count })
      expect(cards).to include("starter-monthly_lineup")
      expect(page.css("a").map { |a| a.text.squish }).to include("All 6", "Yours 0", "Starters 6")
    end

    it "filters to the organization's own, and to the starters" do
      get manage_newsletter_templates_path(show: "yours")
      expect(cards).to eq([ "template-#{org.newsletter_templates.sole.id}" ])
      get manage_newsletter_templates_path(show: "starters")
      expect(cards).to all(start_with("starter-"))
      expect(cards.size).to eq(5)
    end

    it "says how often one of the organization's own was used, and when" do
      template = org.newsletter_templates.create!(name: "Burlesque nights", uses_count: 4, last_used_at: Time.zone.local(2026, 11, 20, 15))
      get manage_newsletter_templates_path
      expect(page.at_css("[data-template-card='template-#{template.id}']").text.squish).to include("Yours · Used 4 times · Last on November 20")
    end
  end

  describe "Use" do
    it "makes a draft from one of the organization's own, counts the use, and opens it in the composer" do
      soon = create(:show, production: production, date_and_time: now + 3.days)
      get manage_newsletter_templates_path
      lineup = org.newsletter_templates.sole

      expect { post manage_use_newsletter_template_path(lineup) }.to change { org.follower_emails.count }.by(1)
      email = org.follower_emails.last
      expect(response).to redirect_to(manage_edit_follower_email_path(email))
      expect(email).to be_draft
      expect(email.subject).to eq("December at Stars & Garters")
      expect(email.blocks.map { |block| block["type"] }).to eq(%w[heading text shows])
      expect(email.blocks[1]).to include("spot" => true, "html" => "")
      expect(email.blocks[2]).to include("show_ids" => [ soon.id ], "mode" => "pick")
      expect(email.created_by).to eq(owner)
      expect(lineup.reload).to have_attributes(uses_count: 1, last_used_at: now)

      # The composer opens it.
      follow_redirect!
      expect(response).to have_http_status(:ok)
    end

    it "starts a starter about the date chosen, and counts nothing" do
      create(:show, production: production, date_and_time: now + 2.days)
      chosen = create(:show, production: production, date_and_time: Time.zone.local(2026, 12, 12, 21))

      # The page offers the dates to choose from.
      get manage_newsletter_templates_path
      window = page.at_css("#use-starter-one_show")
      expect(window.text.squish).to include("Which date is this email about?", "Boylesque · Saturday, December 12 at 9:00 PM")

      post manage_use_newsletter_starter_path("one_show"), params: { show_id: chosen.id }
      email = org.follower_emails.last
      expect(response).to redirect_to(manage_edit_follower_email_path(email))
      expect(email.subject).to eq("Boylesque: Saturday, December 12")
      expect(email.blocks.find { |block| block["type"] == "show" }).to include("show_id" => chosen.id)
    end

    it "makes nothing, and explains, when a template about one date has no date to be about" do
      expect { post manage_use_newsletter_starter_path("one_show") }.not_to(change { FollowerEmail.count })
      expect(response).to redirect_to(manage_newsletter_templates_path)
      expect(flash[:alert]).to eq("One show is about one date, and you have no dates coming up. Add a date, and then start the email.")

      post manage_use_newsletter_starter_path("thank_you")
      expect(flash[:alert]).to eq("Thank you for coming is about a date that has happened, and none of your dates has happened in the last 45 days.")
    end

    it "never takes another organization's date" do
      theirs = create(:show, production: create(:production, organization: create(:organization)), date_and_time: now + 2.days)
      mine = create(:show, production: production, date_and_time: now + 5.days)
      post manage_use_newsletter_starter_path("one_show"), params: { show_id: theirs.id }
      expect(org.follower_emails.last.blocks.find { |block| block["type"] == "show" }).to include("show_id" => mine.id)
    end

    it "is a 404 for a starter that doesn't exist" do
      post manage_use_newsletter_starter_path("nothing_like_it")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "Make it yours, New template, and Save as a template" do
    it "copies a starter into the organization's own, and leaves the starter off the page" do
      expect { post manage_copy_newsletter_starter_path("last_chance") }.to change { org.newsletter_templates.count }.by(1)
      made = org.newsletter_templates.find_by!(starter_key: "last_chance")
      expect(response).to redirect_to(manage_newsletter_template_path(made))
      expect(flash[:notice]).to eq("Last chance is one of your templates now.")
      expect(made).to have_attributes(name: "Last chance", created_by: owner)
      expect(made.wants).to eq("upcoming")

      get manage_newsletter_templates_path
      expect(cards).to include("template-#{made.id}")
      expect(cards).not_to include("starter-last_chance")
    end

    it "makes a new template from a starter under a name, from an email, or with nothing in it" do
      post manage_newsletter_templates_path, params: { name: "  Burlesque   nights ", from: "starter:plain_letter" }
      named = org.newsletter_templates.find_by!(name: "Burlesque nights")
      expect(response).to redirect_to(manage_newsletter_template_path(named))
      expect(named.blocks.map { |block| block["type"] }).to eq(%w[text])

      email = org.follower_emails.create!(subject: "Holiday shows", status: "draft", blocks: [ { "id" => "a", "type" => "heading", "text" => "Hello" } ])
      post manage_newsletter_templates_path, params: { name: "", from: "email:#{email.id}" }
      expect(org.newsletter_templates.find_by!(name: "Holiday shows")).to have_attributes(saved_from_email_id: email.id)

      post manage_newsletter_templates_path, params: { name: "From nothing", from: "blank" }
      expect(org.newsletter_templates.find_by!(name: "From nothing").blocks).to eq([])

      expect { post manage_newsletter_templates_path, params: { name: " ", from: "blank" } }.not_to(change { NewsletterTemplate.count })
      expect(flash[:alert]).to eq("Enter a name for the template.")
    end

    it "saves an email as a template, with its dates left to be chosen each time" do
      show = create(:show, production: production, date_and_time: now + 3.days)
      email = org.follower_emails.create!(subject: "This week at Stars & Garters", preheader: "Three nights", status: "sent", sent_at: now - 1.day, blocks: [
        { "id" => "a", "type" => "text", "html" => "<div>Hi {{first_name}},</div>" },
        { "id" => "b", "type" => "show", "show_id" => show.id, "words" => "Do not miss it." },
        { "id" => "c", "type" => "shows", "heading" => "Also on", "mode" => "upcoming", "show_ids" => [], "days" => 60 },
        { "id" => "d", "type" => "shows", "heading" => "Our picks", "mode" => "pick", "show_ids" => [ show.id ], "days" => 30 }
      ])

      expect { post manage_follower_email_template_path(email), params: { name: "This week" } }.to change { org.newsletter_templates.count }.by(1)
      template = org.newsletter_templates.find_by!(name: "This week")
      expect(response).to redirect_to(manage_newsletter_template_path(template))
      expect(flash[:notice]).to eq("Saved as a template. The dates in it are chosen again each time it is used.")
      expect(template).to have_attributes(subject: "This week at Stars & Garters", preheader: "Three nights", saved_from_email_id: email.id, created_by: owner)
      expect(template.blocks[0]).to include("html" => "<div>Hi {{first_name}},</div>")
      expect(template.blocks[1]).to include("show_id" => nil, "pick" => "upcoming", "words" => "Do not miss it.")
      expect(template.blocks[2]["rule"]).to include("which" => "upcoming", "days" => 60)
      expect(template.blocks[3]).to include("show_ids" => [])
      expect(template.blocks[3]["rule"]).to include("which" => "pick")
      expect(template.blocks.map { |block| block["id"] } & %w[a b c d]).to be_empty
      # The email is as it was.
      expect(email.reload.blocks[1]).to include("show_id" => show.id)

      # With no name given, it takes the email's subject.
      post manage_follower_email_template_path(email)
      expect(org.newsletter_templates.where(name: "This week at Stars & Garters")).to exist

      get manage_newsletter_templates_path
      expect(page.at_css("[data-template-card='template-#{template.id}']").text.squish).to include("Yours · Saved from an email on December 7")
    end
  end

  describe "a template's own page" do
    let!(:show) { create(:show, production: production, date_and_time: now + 3.days) }
    let(:template) { NewsletterTemplate.from_starter!(org, NewsletterStarters.find(org, "monthly_lineup"), user: owner) }

    it "shows what fills itself, and the email it would start today as the mailer draws it" do
      get manage_newsletter_template_path(template)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Monthly lineup", "Start an email from it", "Make a copy", "Delete", "Rename",
                                       "everything coming up in the next 30 days", "marked spot", "December at Stars &amp; Garters")
      expect(response.body).not_to include("{{month}}")
      # Newsletters is the section the sidebar marks.
      expect(page.css("a[href='#{manage_mailing_lists_path}']").map { |a| a["class"].to_s }).to include(a_string_including("bg-gray-200 text-pink-600"))
      expect(page.at_css("iframe")["src"]).to eq(manage_newsletter_template_preview_path(template))

      expect { get manage_newsletter_template_preview_path(template) }.not_to(change { [ FollowerEmail.count, template.reload.uses_count ] })
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("December at Stars &amp; Garters", NewsletterTemplateFill::SPOT_WORDS, "Boylesque", "Unsubscribe")
    end

    it "is renamed in place, copied, and deleted" do
      patch manage_newsletter_template_path(template), params: { newsletter_template: { name: "The month ahead" } }
      expect(response).to redirect_to(manage_newsletter_template_path(template))
      expect(template.reload.name).to eq("The month ahead")
      patch manage_newsletter_template_path(template), params: { newsletter_template: { name: "  " } }
      expect(flash[:alert]).to eq("Enter a name for the template.")
      expect(template.reload.name).to eq("The month ahead")

      post manage_copy_newsletter_template_path(template)
      copy = org.newsletter_templates.find_by!(name: "Copy of The month ahead")
      expect(response).to redirect_to(manage_newsletter_template_path(copy))
      expect(copy.blocks.map { |block| block.except("id") }).to eq(template.blocks.map { |block| block.except("id") })

      expect { delete manage_newsletter_template_path(copy) }.to change { org.newsletter_templates.count }.by(-1)
      expect(response).to redirect_to(manage_newsletter_templates_path)
    end
  end

  # The redesign's page 24: a template is changed in the builder an email is
  # written in, with the parts only a template has.
  describe "a template in the builder" do
    let!(:show) { create(:show, production: production, date_and_time: now + 3.days) }
    let!(:template) { NewsletterTemplate.from_starter!(org, NewsletterStarters.find(org, "monthly_lineup"), user: owner) }
    let(:json) { { "ACCEPT" => "application/json" } }

    def save(blocks, **words)
      patch manage_newsletter_template_path(template), headers: json, as: :json,
            params: { follower_email: words, blocks: blocks.to_h { |block| [ block["id"], block.except("id") ] }, block_order: blocks.map { |block| block["id"] } }
      response.parsed_body
    end

    it "opens from Change, as the builder working on the template, and draws it with today's dates" do
      get manage_newsletter_templates_path
      card = page.at_css("[data-template-card='template-#{template.id}']")
      expect(card.css("a").map { |a| a["href"] }).to include(manage_edit_newsletter_template_path(template))
      get manage_newsletter_template_path(template)
      expect(page.css("a").map { |a| [ a.text.squish, a["href"] ] }).to include([ "Change it", manage_edit_newsletter_template_path(template) ])

      get manage_edit_newsletter_template_path(template)
      expect(response).to have_http_status(:ok)
      builder = page.at_css("[data-controller='email-editor']")
      expect(builder["data-email-editor-save-url-value"]).to eq(manage_newsletter_template_path(template))
      expect(builder["data-email-editor-image-url-value"]).to eq(manage_newsletter_template_images_path(template))
      expect(builder["data-email-editor-nothing-value"]).to eq("This template")
      expect(JSON.parse(builder["data-email-editor-defaults-value"])).to include("show" => { "pick" => "upcoming" }, "shows" => a_hash_including("which" => "upcoming", "layout" => "list"))
      # The blocks go to the builder flat: a marked spot, and the rule's parts beside the layout.
      blocks = JSON.parse(builder["data-email-editor-blocks-value"])
      expect(blocks.map { |block| block["type"] }).to start_with("heading", "text", "shows")
      expect(blocks.second).to include("marks" => [ "spot" ])
      expect(blocks.second).not_to have_key("spot")
      expect(blocks.third).to include("which" => "upcoming", "rule_days" => 30, "skip" => %w[sold_out not_on_sale], "limit" => 12, "layout" => "three")
      expect(blocks.third).not_to have_key("rule")
      expect(page.at_css("iframe[data-email-editor-target='frame']")["src"]).to eq(manage_newsletter_template_canvas_path(template))
      expect(page.at_css("#email_subject")["value"]).to eq("{{month}} at Stars & Garters")
      bar = page.at_css("[data-editor-bar]").text.squish
      expect(bar).to include("Monthly lineup", "Template", "Saved", "Preview", "Start an email from it")
      expect(page.at_css("[data-editor-bar][data-full-screen-bar] a[href='#{manage_newsletter_templates_path}']")["title"]).to eq("Back to Templates")
      expect(page.at_css("[data-editor-bar] a[data-start-email]")["href"]).to eq(manage_use_newsletter_template_path(template))
      expect(response.body).to include("This template", "What a template can do", "Put in a name or the month", "The month&#39;s name")
      expect(response.body).not_to include("Delete this draft", "Send a test")
      # The panels offer the parts only a template has.
      panels = page.css("template[data-email-editor-target='panel']").to_h { |panel| [ panel["data-kind"], panel ] }
      expect(panels["text"].at_css("input[data-array='marks'][value='spot']")["class"]).to include("accent-pink-500")
      expect(panels["show"].at_css("[data-choice='pick']").text.squish).to include("A date coming up", "A date that has just happened")
      expect(panels["shows"].css("select[data-field='which'] option").map(&:text)).to eq(EmailShowsRule::WHICH.values)
      expect(panels["shows"].css("input[data-array='skip']").map { |box| box["value"] }).to eq(%w[sold_out not_on_sale])
      expect(panels["shows"].at_css("[data-choice='layout']").text.squish).to include("A list", "Two across", "Three across")
      expect(panels["shows"].to_html).to include("Which shows", "Coming up in the next", "Leave out", "At most")

      # The canvas: the heading as typed, the spot as its box, and the dates the rule finds today.
      expect { get manage_newsletter_template_canvas_path(template) }.not_to(change { [ FollowerEmail.count, template.reload.uses_count ] })
      canvas = Nokogiri::HTML(response.body)
      wrappers = canvas.css("[data-canvas-blocks] [data-block]")
      expect(wrappers.map { |node| node["data-block"] }).to eq(template.blocks.map { |block| block["id"] })
      expect(wrappers.first.text).to include("{{month}} at Stars & Garters")
      expect(wrappers[1].at_css("[data-empty-block]").text.squish).to eq("A marked spot Your words go here each time.")
      expect(wrappers[2].text.squish).to include("Boylesque", NewsletterTemplateBuilder::LINEUP_CAPTION)
    end

    it "keeps what the builder saves: the subject, a rule, a marked spot, and a date chosen each time" do
      blocks = NewsletterTemplateBuilder.blocks(template)
      heading, spot, lineup = blocks.first(3)
      answer = save([ heading.merge("text" => "{{month}} with us"),
                      spot.merge("marks" => [], "html" => "<div>Hello {{first_name}}</div><script>alert(1)</script>"),
                      { "id" => "new1", "type" => "text", "html" => "<div>These words go</div>", "marks" => [ "spot" ] },
                      lineup.merge("which" => "kind", "kind" => "improv", "rule_days" => "60", "skip" => [ "sold_out" ], "limit" => "6", "layout" => "two",
                                   "show_ids" => [ show.id ], "mode" => "upcoming"),
                      { "id" => "new2", "type" => "show", "pick" => "recent", "show_id" => show.id, "layout" => "beside", "parts" => %w[tagline seats] },
                      { "id" => "new3", "type" => "nonsense" } ],
                    subject: "  {{month}} at   the theater ", preheader: "What is on")
      expect(response).to have_http_status(:ok)
      expect(answer).to include("saved" => true)
      kept = template.reload
      expect(kept).to have_attributes(subject: "{{month}} at the theater", preheader: "What is on")
      expect(kept.blocks.map { |block| block["type"] }).to eq(%w[heading text text shows show])
      expect(kept.blocks[0]).to include("text" => "{{month}} with us")
      # No longer a marked spot: its words are kept, cleaned.
      expect(kept.blocks[1]).to include("html" => "<div>Hello {{first_name}}</div>")
      expect(kept.blocks[1]).not_to have_key("spot")
      # A marked spot keeps no words.
      expect(kept.blocks[2]).to include("id" => "new1", "spot" => true, "html" => "")
      expect(kept.blocks[3]).to include("mode" => "pick", "show_ids" => [], "layout" => "two",
                                        "rule" => { "which" => "kind", "days" => 60, "skip_sold_out" => true, "skip_not_on_sale" => false, "limit" => 6, "kind" => "improv" })
      # A show in a template never names a date.
      expect(kept.blocks[4]).to include("show_id" => nil, "pick" => "recent", "layout" => "beside", "parts" => %w[tagline seats])
      expect(kept).to be_fills_itself
      expect(kept.wants).to eq("recent")
      # The answer is what the builder holds next: the blocks flat again, and the template drawn again.
      expect(answer["blocks"].map { |block| block["id"] }).to eq(kept.blocks.map { |block| block["id"] })
      expect(answer["blocks"][2]).to include("marks" => [ "spot" ])
      expect(answer["blocks"][3]).to include("which" => "kind", "kind" => "improv", "rule_days" => 60, "skip" => [ "sold_out" ], "limit" => 6)
      expect(answer["canvas"]).to include("{{month}} with us", "A marked spot", "data-canvas-blocks")
      expect(FollowerEmail.count).to eq(0)

      # Renaming still works beside it, and an email started from it is filled in.
      patch manage_newsletter_template_path(template), params: { newsletter_template: { name: "The month ahead" } }
      expect(kept.reload).to have_attributes(name: "The month ahead", subject: "{{month}} at the theater")
      gone = create(:show, production: production, date_and_time: now - 2.days)
      post manage_use_newsletter_template_path(template), params: { show_id: gone.id }
      email = org.follower_emails.sole
      expect(email.subject).to eq("December at the theater")
      expect(email.blocks.map { |block| block["type"] }).to eq(%w[heading text text shows show])
      expect(email.blocks[2]).to include("spot" => true, "html" => "")
      expect(email.blocks[4]).to include("show_id" => gone.id)
    end

    it "says in place of a block with nothing to draw today what an email started from it gets" do
      template.update!(blocks: [ { "id" => "a", "type" => "shows", "mode" => "pick", "show_ids" => [], "rule" => EmailShowsRule::DEFAULT.merge("which" => "pick") },
                                 { "id" => "b", "type" => "shows", "mode" => "pick", "show_ids" => [], "rule" => EmailShowsRule::DEFAULT.merge("which" => "kind", "kind" => "standup") },
                                 { "id" => "c", "type" => "show", "show_id" => nil, "pick" => "recent" } ])
      get manage_newsletter_template_canvas_path(template)
      notes = Nokogiri::HTML(response.body).css("[data-block] [data-empty-block]").map { |node| node.text.squish }
      expect(notes).to eq([ "Several shows #{NewsletterTemplateBuilder::PICKED_EACH_TIME}", "Several shows #{NewsletterTemplateBuilder::NO_DATES}",
                            "A show #{NewsletterTemplateBuilder::DATE_EACH_TIME}" ])
    end

    it "takes a picture for an image block, and refuses a file that isn't one" do
      post manage_newsletter_template_images_path(template), params: { image: fixture_file_upload("test_image.png", "image/png") }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("id" => template.reload.images.blobs.sole.id)
      post manage_newsletter_template_images_path(template), params: { image: fixture_file_upload("test_image.png", "application/pdf") }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(template.reload.images.count).to eq(1)
    end
  end

  describe "another organization's template" do
    let(:other) { create(:organization, :pro, name: "Another House") }
    let!(:theirs) { other.newsletter_templates.create!(name: "Their secret lineup", subject: "Theirs") }
    let!(:their_email) { other.follower_emails.create!(subject: "Their email", status: "draft") }

    it "is a 404 on every address, and nothing of it changes" do
      get manage_newsletter_template_path(theirs)
      expect(response).to have_http_status(:not_found)
      get manage_newsletter_template_preview_path(theirs)
      expect(response).to have_http_status(:not_found)
      get manage_edit_newsletter_template_path(theirs)
      expect(response).to have_http_status(:not_found)
      get manage_newsletter_template_canvas_path(theirs)
      expect(response).to have_http_status(:not_found)
      post manage_newsletter_template_images_path(theirs), params: { image: fixture_file_upload("test_image.png", "image/png") }
      expect(response).to have_http_status(:not_found)
      patch manage_newsletter_template_path(theirs), params: { blocks: { "a" => { "type" => "heading", "text" => "Mine now" } }, block_order: [ "a" ] }, as: :json
      expect(response).to have_http_status(:not_found)
      patch manage_newsletter_template_path(theirs), params: { newsletter_template: { name: "Mine now" } }
      expect(response).to have_http_status(:not_found)
      post manage_use_newsletter_template_path(theirs)
      expect(response).to have_http_status(:not_found)
      post manage_copy_newsletter_template_path(theirs)
      expect(response).to have_http_status(:not_found)
      delete manage_newsletter_template_path(theirs)
      expect(response).to have_http_status(:not_found)
      post manage_follower_email_template_path(their_email)
      expect(response).to have_http_status(:not_found)
      post manage_newsletter_templates_path, params: { name: "Theirs", from: "email:#{their_email.id}" }
      expect(response).to have_http_status(:not_found)

      expect(theirs.reload).to have_attributes(name: "Their secret lineup", uses_count: 0)
      expect(org.newsletter_templates.count).to eq(0)
      expect(org.follower_emails.count).to eq(0)

      get manage_newsletter_templates_path
      expect(response.body).not_to include("Their secret lineup", "Their email")
    end
  end

  describe "Your look" do
    it "has the look's cards and a sample email, and no Save button" do
      get manage_newsletter_look_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Your look", "The top of each email", "Colors", "Lettering and buttons", "The foot of each email")
      # Over the sample: a computer and a phone button (icons, the computer pressed), and a Dark mode switch that starts off.
      controls = page.at_css("[data-look-sample] [data-preview-controls]")
      screens = controls.css("button[data-newsletter-look-target='device']")
      expect(screens.map { |button| [ button["data-device"], button["aria-label"], button["title"], button["aria-pressed"], button["data-action"] ] })
        .to eq([ [ "computer", "Computer", "Computer", "true", "click->newsletter-look#device" ], [ "phone", "Phone", "Phone", "false", "click->newsletter-look#device" ] ])
      expect(screens.map { |button| button.at_css("svg[aria-hidden='true']") }).to all(be_present)
      switch = controls.at_css("[data-preview-dark] input[type='checkbox'][data-newsletter-look-target='dark']")
      expect(switch["aria-label"]).to eq("Dark mode")
      expect(switch["data-action"]).to eq("change->newsletter-look#dark")
      expect(switch["checked"]).to be_nil
      expect(switch["name"]).to be_nil
      expect(controls.at_css("[data-preview-dark] label[for='#{switch['id']}']").text).to eq("Dark mode")
      expect(page.css("[data-newsletter-look-target='view']")).to be_empty
      expect(page.css("button, input[type=submit]").map { |button| button.text.squish }).not_to include("Save")
      expect(page.at_css("iframe")["src"]).to include(manage_newsletter_look_preview_path)
    end

    it "saves each choice as it is made, and answers what the color check finds" do
      patch manage_newsletter_look_path, as: :json, params: { organization: { email_header_style: "name", email_header_align: "left" } }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("saved" => true, "check" => [], "header" => "name")
      expect(org.reload).to have_attributes(email_header_style: "name", email_header_align: "left")

      patch manage_newsletter_look_path, as: :json, params: { organization: {
        email_accent_color: "#0F766E", email_page_color: "#fdf2f8", email_font: "classic", email_heading_font: "typewriter", email_button_shape: "pill",
        email_footer_line: "  Comedy   since 2019 ", email_footer_links: "0", email_footer_tickets: "0", email_website_url: "starsandgarters.example", email_instagram: "@sg"
      } }
      expect(org.reload).to have_attributes(
        email_accent_color: "#0f766e", email_page_color: "#fdf2f8", email_font: "classic", email_heading_font: "typewriter", email_button_shape: "pill",
        email_footer_line: "Comedy since 2019", email_footer_links: false, email_footer_tickets: false,
        email_website_url: "https://starsandgarters.example", email_instagram: "@sg",
        # What wasn't posted is as it was.
        email_header_style: "name", email_header_align: "left"
      )

      # A color that isn't one, and a choice that isn't offered, change nothing or fall back to the standard.
      patch manage_newsletter_look_path, as: :json, params: { organization: { email_accent_color: "javascript:red", email_page_color: "nope", email_heading_font: "comic" } }
      expect(org.reload).to have_attributes(email_accent_color: "#0f766e", email_page_color: "#fdf2f8", email_heading_font: nil)

      # The standard page color is kept as nothing.
      patch manage_newsletter_look_path, as: :json, params: { organization: { email_page_color: "#F5F5F5" } }
      expect(org.reload.email_page_color).to be_nil
      expect(org.email_page).to eq("#f5f5f5")
    end

    it "speaks about a color only when it would be hard to read" do
      patch manage_newsletter_look_path, as: :json, params: { organization: { email_accent_color: "#fde047" } }
      expect(response.parsed_body["check"]).to eq([ "White words on this yellow would be hard to read, and so would links in it. Choose a darker color for buttons and lines." ])
      get manage_newsletter_look_path
      expect(response.body).to include("White words on this yellow would be hard to read")

      patch manage_newsletter_look_path, as: :json, params: { organization: { email_accent_color: "#1e3a8a" } }
      expect(response.parsed_body["check"]).to eq([])
      get manage_newsletter_look_path
      expect(response.body).not_to include("hard to read")
    end

    it "takes a logo and a banner the moment they are chosen, and refuses a file that isn't a picture" do
      picture = -> { Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/test_image.png"), "image/png") }
      patch manage_newsletter_look_path, params: { organization: { logo: picture.call } }, headers: { "Accept" => "application/json" }
      expect(response.parsed_body).to include("saved" => true)
      expect(response.parsed_body["logo"]).to be_present
      expect(org.reload.logo).to be_attached

      patch manage_newsletter_look_path, params: { organization: { email_banner: picture.call, email_header_style: "banner" } }, headers: { "Accept" => "application/json" }
      expect(response.parsed_body).to include("header" => "banner")
      expect(org.reload.email_banner).to be_attached

      pdf = Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/test_document.pdf"), "application/pdf")
      patch manage_newsletter_look_path, params: { organization: { logo: pdf, email_footer_line: "Not kept" } }, headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq("saved" => false, "error" => "Use a PNG, JPEG, or WebP picture under 8 MB.")
      expect(org.reload.email_footer_line).not_to eq("Not kept")
    end

    it "draws a sample email in the look, as the mailer draws it" do
      create(:show, production: production, date_and_time: now + 3.days)
      org.update!(email_accent_color: "#0f766e", email_header_style: "name", email_mailing_address: "1 Main St, Chicago, IL 60601")
      get manage_newsletter_look_preview_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("A heading in your lettering", "Boylesque", "A button", "#0f766e", "Stars &amp; Garters", "1 Main St, Chicago, IL 60601", "Unsubscribe")
      expect(response.body).not_to include("{{first_name}}")
      get manage_newsletter_look_preview_path(dark: 1)
      expect(response).to have_http_status(:ok)
    end

    it "leaves replies and the mailing address in Newsletters settings, with a line that points here" do
      get manage_mailing_list_settings_path(section: "replies")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Replies and mailing address", "Change your look")
      expect(page.css("a[href='#{manage_newsletter_look_path}']")).to be_present
      # The old address of the look's sample still answers.
      get manage_mailing_list_settings_look_preview_path
      expect(response).to redirect_to(manage_newsletter_look_preview_path)
    end
  end

  describe "someone on the production team who isn't a manager" do
    let(:member) { create(:user, password: password) }

    it "is kept out of Templates and Your look" do
      create(:organization_role, user: member, organization: org, company_role: "member")
      template = org.newsletter_templates.create!(name: "Burlesque nights")
      sign_in(member)

      [ manage_newsletter_templates_path, manage_newsletter_template_path(template), manage_newsletter_template_preview_path(template),
        manage_newsletter_look_path, manage_newsletter_look_preview_path ].each do |path|
        get path
        expect(response).not_to have_http_status(:ok), "#{path} opened for someone who isn't a manager"
        expect(response.body).not_to include("Burlesque nights")
      end
      expect { post manage_use_newsletter_template_path(template) }.not_to(change { FollowerEmail.count })
      expect { delete manage_newsletter_template_path(template) }.not_to(change { NewsletterTemplate.count })
      expect { patch manage_newsletter_look_path, as: :json, params: { organization: { email_accent_color: "#0f766e" } } }
        .not_to(change { org.reload.email_accent_color })
    end
  end
end
