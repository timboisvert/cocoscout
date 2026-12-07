# frozen_string_literal: true

require "rails_helper"

# One of an organization's own templates (Newsletters, Templates).
RSpec.describe NewsletterTemplate do
  let(:org) { create(:organization, name: "Stars & Garters") }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let(:show) { create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 21)) }

  it "needs a name, and reads what its blocks say about it" do
    expect(org.newsletter_templates.new(name: " ")).not_to be_valid
    expect(org.newsletter_templates.new(name: "x" * 81)).not_to be_valid
    template = org.newsletter_templates.create!(name: "Plain", subject: "News", blocks: [ { "id" => "a", "type" => "text", "html" => "<p>Hi</p>" } ])
    expect(template).not_to be_starter
    expect(template.fills_itself?).to be(false)
    expect(template.month?).to be(false)
    expect(template.marked_spots?).to be(false)
    expect(template.wants).to be_nil
    expect(template.uses_count).to eq(0)
  end

  it "makes a starter the organization's own, with ids of its own, leaving the starter as it was" do
    starter = NewsletterStarters.find(org, "monthly_lineup")
    template = described_class.from_starter!(org, starter)
    expect(template).to have_attributes(name: "Monthly lineup", starter_key: "monthly_lineup", subject: "{{month}} at Stars & Garters")
    expect(template.blocks.map { |block| block.except("id") }).to eq(starter.blocks.map { |block| block.except("id") })
    expect(template.blocks.map { |block| block["id"] } & starter.blocks.map { |block| block["id"] }).to be_empty
    expect(template).to be_fills_itself
  end

  it "gives every organization Monthly lineup once, and never makes it again after it is deleted" do
    described_class.made_for!(org)
    expect(org.newsletter_templates.pluck(:name)).to eq([ "Monthly lineup" ])
    expect(org.reload.newsletter_templates_made_at).to be_present

    described_class.made_for!(org)
    expect(org.newsletter_templates.count).to eq(1)

    org.newsletter_templates.destroy_all
    described_class.made_for!(org.reload)
    expect(org.newsletter_templates.count).to eq(0)
  end

  it "saves an email as a template: its layout, words, and pictures, with its dates left to be chosen each time" do
    email = org.follower_emails.create!(subject: "Burlesque nights", preheader: "Two nights only", status: "sent", sent_at: 2.days.ago, blocks: [
      { "id" => "a", "type" => "text", "html" => "<p>Come along.</p>" },
      { "id" => "b", "type" => "show", "show_id" => show.id, "words" => "Our best one" },
      { "id" => "c", "type" => "shows", "heading" => "Also", "mode" => "pick", "show_ids" => [ show.id ], "days" => 30 },
      { "id" => "d", "type" => "shows", "heading" => "Coming up", "mode" => "upcoming", "show_ids" => [], "days" => 60 },
      { "id" => "e", "type" => "discount", "code" => "SAVE5", "show_id" => show.id, "words" => "Five off" }
    ])
    email.images.attach(io: File.open(Rails.root.join("spec/fixtures/files/test_image.png")), filename: "a.png", content_type: "image/png")

    template = described_class.from_email!(email, name: "  Burlesque   nights ")
    expect(template).to have_attributes(name: "Burlesque nights", subject: "Burlesque nights", preheader: "Two nights only", saved_from_email: email, starter_key: nil)
    text, one, picked, upcoming, discount = template.blocks
    expect(text).to include("type" => "text", "html" => "<p>Come along.</p>")
    expect(one).to include("show_id" => nil, "pick" => "upcoming", "words" => "Our best one")
    expect(picked).to include("show_ids" => [], "heading" => "Also", "layout" => "list")
    expect(picked["rule"]).to include("which" => "pick")
    expect(upcoming["rule"]).to include("which" => "upcoming", "days" => 60)
    expect(discount).to include("code" => "SAVE5", "show_id" => nil)
    expect(template.images.blobs.map(&:id)).to eq(email.images.blobs.map(&:id))
    expect(template.wants).to eq("upcoming")
    expect(template).to be_fills_itself
    # The email is as it was.
    expect(email.reload.blocks[1]["show_id"]).to eq(show.id)
  end

  it "copies itself under a new name, and counts each use" do
    template = described_class.from_starter!(org, NewsletterStarters.find(org, "plain_letter"))
    copy = template.copy!
    expect(copy).to have_attributes(name: "Copy of A plain letter", starter_key: nil, subject: template.subject, uses_count: 0)
    expect(copy.blocks.map { |block| block.except("id") }).to eq(template.blocks.map { |block| block.except("id") })

    travel_to(Time.zone.local(2026, 11, 20, 12)) { template.used! }
    template.used!
    expect(template).to have_attributes(uses_count: 2)
    expect(template.last_used_at).to be_present
    expect(org.newsletter_templates.listed.first).to eq(template)
  end
end
