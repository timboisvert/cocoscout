# frozen_string_literal: true

require "rails_helper"

# A template that fills itself (the Newsletters redesign, page 24): a rule
# in place of fixed shows, the month, a marked spot, and a date chosen each
# time, all turned into a real draft on the day the template is used.
RSpec.describe NewsletterTemplateFill do
  let(:owner) { create(:user) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner, time_zone: "Central Time (US & Canada)") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:burlesque) { create(:production, organization: org, name: "Boylesque", genre: "variety") }
  let(:improv) { create(:production, organization: org, name: "Pavlov Improv", genre: "improv") }
  let(:now) { Time.zone.local(2026, 12, 7, 10) }

  def date(production, days, status: "on_sale")
    create(:show, production: production, date_and_time: now + days.days).tap do |show|
      TicketListing.create!(show: show, status: status) if status
    end
  end

  def lineup(rule = {}, layout: "three")
    org.newsletter_templates.create!(name: "Lineup", subject: "{{month}} at Stars & Garters", blocks: [
      { "id" => "h", "type" => "heading", "text" => "{{month}} at Stars & Garters" },
      { "id" => "s", "type" => "text", "html" => "", "spot" => true },
      { "id" => "l", "type" => "shows", "heading" => "", "mode" => "pick", "show_ids" => [], "days" => 30, "layout" => layout,
        "rule" => EmailShowsRule::DEFAULT.merge(rule.stringify_keys) }
    ])
  end

  around { |example| travel_to(now) { example.run } }

  describe "a rule in place of fixed shows" do
    it "becomes the real dates on that day: everything coming up inside its days, soonest first" do
      soon = date(burlesque, 3)
      later = date(improv, 20)
      date(burlesque, 45)
      create(:show, production: burlesque, date_and_time: now + 5.days, canceled: true)
      date(create(:production, organization: create(:organization)), 4)

      blocks = described_class.new(org, lineup).blocks
      expect(blocks.last).to include("type" => "shows", "mode" => "pick", "show_ids" => [ soon.id, later.id ], "layout" => "three")
      expect(blocks.last).not_to have_key("rule")
      expect(blocks.map { |block| block["id"] } & %w[h s l]).to be_empty

      # A wider rule reaches further; "at most" stops it.
      expect(described_class.new(org, lineup({ "days" => 60 })).blocks.last["show_ids"].size).to eq(3)
      expect(EmailShowsRule.show_ids(org, { "which" => "upcoming", "days" => 60, "limit" => 3 }).first(2)).to eq([ soon.id, later.id ])
      expect(EmailShowsRule.show_ids(org, { "which" => "upcoming", "days" => 60, "limit" => 4 }).size).to eq(3)
      expect(EmailShowsRule.clean(org, { "which" => "upcoming", "days" => 45, "limit" => 5 })).to include("days" => 30, "limit" => 12)
    end

    it "leaves out dates that are sold out and dates not on sale yet, when the rule says so" do
      on_sale = date(burlesque, 3)
      sold_out = date(burlesque, 4)
      draft = date(improv, 5, status: "draft")
      nothing = date(improv, 6, status: nil)
      allow_any_instance_of(Ticketing::Inventory).to receive(:sold_out?) { |inventory| inventory.instance_variable_get(:@listing).id == sold_out.ticket_listing.id }

      everything = EmailShowsRule.show_ids(org, { "which" => "upcoming" })
      expect(everything).to eq([ on_sale.id, sold_out.id, draft.id, nothing.id ])
      expect(EmailShowsRule.show_ids(org, { "which" => "upcoming", "skip_sold_out" => true })).to eq([ on_sale.id, draft.id, nothing.id ])
      expect(EmailShowsRule.show_ids(org, { "which" => "upcoming", "skip_not_on_sale" => true })).to eq([ on_sale.id, sold_out.id ])
      expect(EmailShowsRule.show_ids(org, { "which" => "upcoming", "skip_sold_out" => true, "skip_not_on_sale" => true })).to eq([ on_sale.id ])
    end

    it "keeps every date for an organization with no ticket page, where nothing is ever on sale" do
      profile.update!(enabled: false)
      first = date(burlesque, 3, status: nil)
      second = date(improv, 6, status: nil)
      expect(EmailShowsRule.show_ids(org, { "which" => "upcoming", "skip_sold_out" => true, "skip_not_on_sale" => true })).to eq([ first.id, second.id ])
    end

    it "finds one kind of show, one contractor's shows, and nothing for shows picked each time" do
      boylesque = date(burlesque, 3)
      date(improv, 4)
      contractor = create(:contractor, organization: org, name: "The Holly Problem")
      holly = create(:production, organization: org, name: "The Holly Problem", production_type: "third_party")
      create(:contract, organization: org, contractor: contractor, production: holly, status: :active)
      theirs = date(holly, 5)

      expect(EmailShowsRule.show_ids(org, { "which" => "kind", "kind" => "variety" })).to eq([ boylesque.id ])
      expect(EmailShowsRule.show_ids(org, { "which" => "kind", "kind" => "not a kind" })).to eq([])
      expect(EmailShowsRule.show_ids(org, { "which" => "contractor", "contractor_id" => contractor.id })).to eq([ theirs.id ])
      # Another organization's contractor is nobody here.
      other = create(:contractor, organization: create(:organization))
      expect(EmailShowsRule.show_ids(org, { "which" => "contractor", "contractor_id" => other.id })).to eq([])
      expect(EmailShowsRule.show_ids(org, { "which" => "pick" })).to eq([])
      expect(EmailShowsRule.fills_itself?({ "which" => "pick" })).to be(false)

      expect(described_class.new(org, lineup({ "which" => "pick" })).blocks.last).to include("mode" => "pick", "show_ids" => [])
    end

    it "is said in plain words, with no count of dates" do
      expect(EmailShowsRule.words(org, { "which" => "upcoming", "days" => 30 })).to eq("Everything coming up in the next 30 days.")
      expect(EmailShowsRule.words(org, { "which" => "kind", "kind" => "improv", "skip_sold_out" => true, "skip_not_on_sale" => true }))
        .to eq("Improv coming up in the next 30 days, leaving out dates that are sold out and dates not on sale yet.")
      contractor = create(:contractor, organization: org, name: "The Holly Problem")
      expect(EmailShowsRule.words(org, { "which" => "contractor", "contractor_id" => contractor.id, "days" => 60 }))
        .to eq("The Holly Problem's shows coming up in the next 60 days.")
      expect(EmailShowsRule.words(org, { "which" => "pick" })).to eq("Shows you pick each time you start an email.")
    end
  end

  describe "starting an email from a template" do
    it "writes the month, leaves the marked spot empty, fills the rule, and counts the use" do
      soon = date(burlesque, 3)
      template = lineup
      email = described_class.new(org, template).draft!(user: owner)

      expect(email).to be_persisted.and be_draft
      expect(email.subject).to eq("December at Stars & Garters")
      expect(email.blocks[0]).to include("type" => "heading", "text" => "December at Stars & Garters")
      expect(email.blocks[1]).to include("type" => "text", "html" => "", "spot" => true)
      expect(email.blocks[2]).to include("mode" => "pick", "show_ids" => [ soon.id ], "layout" => "three")
      expect(email.created_by).to eq(owner)
      expect(email.list_ids).to eq([ MailingList.main_for!(org).id ])
      expect(email.shows).to eq([ soon ])
      expect(template.reload).to have_attributes(uses_count: 1, last_used_at: now)
      # The template itself is as it was.
      expect(template.blocks[2]["rule"]).to include("which" => "upcoming")
    end

    it "reads the month in the organization's own time zone" do
      # 11:30 PM on November 30 in Chicago is already December in UTC.
      late = Time.utc(2026, 12, 1, 5, 30)
      expect(described_class.new(org, lineup, at: late).subject).to eq("November at Stars & Garters")
    end

    it "says whether a draft still has an empty marked spot, and the check before sending names it" do
      email = described_class.new(org, lineup).draft!(user: owner)
      expect(described_class.empty_spot?(email)).to be(true)
      check = FollowerEmailCheck.new(email, probe_links: false)
      expect(check.fixes.map(&:title)).to include("Write your words in the marked spot.")

      # The composer saves its blocks without posting the mark; it is kept.
      spot = email.blocks[1]
      posted = email.blocks.to_h { |block| [ block["id"], block.slice("type", "text", "heading", "mode", "show_ids", "days") ] }
      posted[spot["id"]] = { "type" => "text", "html" => "<div>Here is what we have for you.</div>" }
      email.update!(blocks: EmailBlocks.clean(email, posted, email.blocks.map { |block| block["id"] }))
      expect(email.blocks[1]).to include("spot" => true, "html" => "<div>Here is what we have for you.</div>")
      expect(email.blocks[2]).to include("layout" => "three")
      expect(described_class.empty_spot?(email)).to be(false)
      expect(FollowerEmailCheck.new(email, probe_links: false).items.map(&:title)).not_to include("Write your words in the marked spot.")

      # An email written without a template has no spot at all.
      plain = org.follower_emails.create!(subject: "Hi", blocks: [ { "id" => "a", "type" => "text", "html" => "" } ])
      expect(described_class.empty_spot?(plain)).to be(false)
    end

    it "writes a date chosen each time into the words and the show block" do
      soonest = date(burlesque, 2)
      chosen = create(:show, production: improv, date_and_time: Time.zone.local(2026, 12, 12, 21), secondary_name: "Pavlov: the holiday one")
      starter = NewsletterStarters.find(org, "one_show")

      email = described_class.new(org, starter, show: chosen).draft!(user: owner)
      expect(email.subject).to eq("Pavlov: the holiday one: Saturday, December 12")
      expect(email.blocks[0]["html"]).to include("Pavlov: the holiday one is Saturday, December 12 at 9:00 PM", "Hi {{first_name}},")
      expect(email.blocks[1]).to include("type" => "show", "show_id" => chosen.id)
      expect(email.blocks[1]).not_to have_key("pick")

      # With no date named, it is about the soonest one.
      expect(described_class.new(org, starter).draft!(user: owner).blocks[1]["show_id"]).to eq(soonest.id)
    end

    it "escapes a title written into a text block's words" do
      show = create(:show, production: create(:production, organization: org, name: "Tom & <b>Jerry</b>"), date_and_time: now + 2.days)
      email = described_class.new(org, NewsletterStarters.find(org, "one_show"), show: show).draft!(user: owner)
      expect(email.blocks[0]["html"]).to include("Tom &amp; &lt;b&gt;Jerry&lt;/b&gt; is")
      expect(email.subject).to start_with("Tom & <b>Jerry</b>:")
    end

    it "refuses a template about one date when there is no date for it to be about" do
      expect { described_class.new(org, NewsletterStarters.find(org, "one_show")).draft!(user: owner) }.to raise_error(described_class::NeedsShow)
      expect(org.follower_emails.count).to eq(0)
    end

    it "sends Thank you for coming to the people who bought tickets to the date" do
      past = create(:show, production: burlesque, date_and_time: now - 2.days)
      email = described_class.new(org, NewsletterStarters.find(org, "thank_you")).draft!(user: owner)
      expect(email.subject).to eq("Thank you for coming to Boylesque")
      expect(email.targets).to include("bought_production_ids" => [ past.production_id ], "list_ids" => [])
    end

    it "hands the template's pictures to the email" do
      template = org.newsletter_templates.create!(name: "With a picture", blocks: [])
      template.images.attach(io: File.open(Rails.root.join("spec/fixtures/files/test_image.png")), filename: "a.png", content_type: "image/png")
      template.update!(blocks: [ { "id" => "i", "type" => "image", "image_id" => template.images.blobs.first.id, "alt" => "A poster", "url" => "" } ])
      email = described_class.new(org, template).draft!(user: owner)
      expect(email.images.blobs.map(&:id)).to eq(template.images.blobs.map(&:id))
      expect(email.blocks.first["image_id"]).to eq(template.images.blobs.first.id)
    end
  end

  describe "the email a template would start today" do
    it "is the mailer's own output, with the marked spot drawn and the lineup three across, and keeps nothing" do
      date(burlesque, 3)
      date(improv, 4)
      template = lineup
      html = nil
      expect { html = described_class.preview_html(org, template, first_name: "Sam") }.not_to(change { [ FollowerEmail.count, template.reload.uses_count ] })
      expect(html).to include("December at Stars &amp; Garters", described_class::SPOT_WORDS, "Boylesque", "Pavlov Improv", "lineup-cell", "Unsubscribe")
      # Two dates are two boxes: nothing fills out the row.
      expect(Nokogiri::HTML(html).css("div.lineup-cell").size).to eq(2)
    end

    # A poster has a small and a large size and no other: a show block
    # that named another raised for every production with a poster.
    it "draws a show block for a date whose production has a poster" do
      poster = burlesque.posters.new(name: "Main")
      poster.image.attach(io: File.open(Rails.root.join("spec/fixtures/files/test_image.png")), filename: "poster.png", content_type: "image/png")
      poster.save!
      date(burlesque, 3)
      html = described_class.preview_html(org, NewsletterStarters.find(org, "one_show"))
      expect(Nokogiri::HTML(html).css("img").map { |image| image["alt"] }).to include("Boylesque")
    end

    it "draws a lineup two across, and as a list when that is its layout" do
      date(burlesque, 3)
      date(improv, 4)
      two = Nokogiri::HTML(described_class.preview_html(org, lineup({}, layout: "two")))
      expect(two.css("div.lineup-cell").size).to eq(2)
      expect(two.css("div.lineup-cell").first["style"]).to include("display:inline-block;width:50%")
      list = described_class.preview_html(org, lineup({}, layout: "list"))
      expect(list).to include("Boylesque")
      # The phone rule for a lineup's boxes is in every email's styles; a
      # list draws none of the boxes.
      expect(Nokogiri::HTML(list).css("div.lineup-cell")).to be_empty
    end
  end
end
