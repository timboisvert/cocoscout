# frozen_string_literal: true

require "rails_helper"

# Your look (the Newsletters redesign, page 23): the top, colors, lettering,
# buttons, and foot of every email an organization sends its followers.
RSpec.describe "A newsletter's look", type: :mailer do
  let(:org) do
    create(:organization, name: "Stars & Garters", newsletter_reply_to: "box@starsandgarters.example",
                          email_mailing_address: "1 Main St, Chicago, IL 60601", email_footer_line: "Chicago's home for weird, wonderful comedy",
                          email_website_url: "https://starsandgarters.example", email_instagram: "@starsandgarters")
  end
  let(:blocks) do
    [ { "id" => "a", "type" => "heading", "text" => "A heading" },
      { "id" => "b", "type" => "text", "html" => "<div>Hi {{first_name}}, here is <a href=\"https://example.com\">a link</a>.</div>" },
      { "id" => "c", "type" => "button", "label" => "Get tickets", "url" => "https://example.com/tickets-page" },
      { "id" => "d", "type" => "quote", "text" => "The best night out.", "by" => "Someone" } ]
  end
  let(:email) { org.follower_emails.create!(subject: "Hello", blocks: blocks, status: "draft") }

  def html_for(organization = org)
    message = FollowerMailer.preview(organization.follower_emails.find(email.id), "Sam").message
    message.html_part.body.decoded
  end

  # The email exactly as it was drawn before Your look had its new choices
  # (recorded from the code before them, and again when a show's poster
  # could sit beside its words, which added a phone rule to every email's
  # styles and nothing else). An organization that has changed nothing gets
  # the same email, byte for byte.
  it "is unchanged for an organization that has chosen nothing new" do
    golden = Rails.root.join("spec/fixtures/files/follower_email_default_look.html")
    html = html_for.gsub(/fe-\d+/, "fe-N")
    File.write(golden, html) if ENV["RECORD_LOOK"] == "1"
    expect(html).to eq(File.read(golden))
  end

  it "puts the organization's name in type at the top, in its color, on the left when that is chosen" do
    org.update!(email_header_style: "name", email_accent_color: "#0f766e")
    top = Nokogiri::HTML(html_for).at_css(".top-name")
    expect(top.text).to eq("Stars & Garters")
    expect(top["style"]).to include("color:#0f766e")
    expect(top.parent["style"]).to include("text-align:center")
    expect(html_for).not_to include(">SG</td>")

    org.update!(email_header_align: "left")
    expect(Nokogiri::HTML(html_for).at_css(".top-name").parent["style"]).to include("text-align:left")
  end

  it "puts the logo, or the two letters, on the left when that is chosen" do
    org.update!(email_header_align: "left")
    letters = Nokogiri::HTML(html_for).at_xpath("//td[text()='SG']")
    expect(letters.ancestors("table").first["align"]).to eq("left")
    expect(letters.ancestors("div").first["style"]).to include("text-align:left")
  end

  it "shows a banner only when one is there, and the logo until then" do
    org.update!(email_header_style: "banner")
    expect(org.email_header).to eq("logo")
    expect(html_for).to include(">SG</td>")
    org.email_banner.attach(io: File.open(Rails.root.join("spec/fixtures/files/test_image.png")), filename: "banner.png", content_type: "image/png")
    expect(org.reload.email_header).to eq("banner")
    expect(Nokogiri::HTML(html_for).at_css(".card > img")["alt"]).to eq("Stars & Garters")
  end

  it "draws buttons, links, and lines in any color chosen, and falls back to pink for anything that isn't a color" do
    org.update!(email_accent_color: "#0f766e")
    html = html_for
    expect(html).to include(".words a { color: #0f766e; }", "background-color:#0f766e;color:#ffffff", "border-left:3px solid #0f766e", "height:3px;background-color:#0f766e")
    expect(html).not_to include("#ec4899")

    org.update_columns(email_accent_color: "red; } body { display:none")
    expect(html_for).to include(".words a { color: #ec4899; }")
    expect(html_for).not_to include("display:none")
    # The five named colors from before still read.
    org.update_columns(email_accent_color: "#1e3a8a")
    expect(org.email_accent).to eq("#1e3a8a")
  end

  it "colors the page behind the email, and leaves the email itself white" do
    org.update!(email_page_color: "#fdf2f8")
    html = html_for
    expect(html).to include("background-color: #fdf2f8; }", ".card { background-color: #ffffff;")
    expect(html).not_to include("#f5f5f5")
  end

  it "sets headings in lettering of their own, and the words in theirs" do
    org.update!(email_font: "classic")
    html = html_for
    expect(html).to include("body { font-family: Georgia, 'Times New Roman', Times, serif;")
    expect(html).not_to include(".top-name {")

    org.update!(email_heading_font: "typewriter")
    html = html_for
    expect(html).to include("body { font-family: Georgia, 'Times New Roman', Times, serif;", "h1, h2, h3, .top-name { font-family: 'Courier New', Courier, monospace; }")
    # The heading block is an h2, so the rule reaches it.
    expect(Nokogiri::HTML(html).at_css("h2").text).to eq("A heading")
    # A lettering that isn't offered is the words' own.
    org.update_columns(email_heading_font: "comic")
    expect(html_for).not_to include(".top-name {")
  end

  it "draws buttons square, rounded, or as pills" do
    radius = -> { Nokogiri::HTML(html_for).at_css("a.button")["style"][/border-radius:[^;]+/] }
    expect(radius.call).to eq("border-radius:4px")
    org.update!(email_button_shape: "square")
    expect(radius.call).to eq("border-radius:0")
    org.update!(email_button_shape: "pill")
    expect(radius.call).to eq("border-radius:999px")
  end

  it "leaves the website and social links off the foot when their switch is off, and keeps the address and Unsubscribe" do
    org.update!(email_footer_links: false)
    foot = Nokogiri::HTML(html_for).at_css(".foot")
    expect(foot.text).not_to include("Website", "Instagram")
    expect(foot.text.squish).to include("Chicago's home for weird, wonderful comedy", "1 Main St, Chicago, IL 60601", "Unsubscribe", "Sent with CocoScout")
  end

  it "leaves the ticket page off the foot when its switch is off" do
    TicketingProfile.for(org).update!(enabled: true, slug: "starsandgarters")
    expect(Nokogiri::HTML(html_for).at_css(".foot").text).to include("Every date, with tickets:")
    org.update!(email_footer_tickets: false)
    foot = Nokogiri::HTML(html_for).at_css(".foot")
    expect(foot.text).not_to include("Every date, with tickets:")
    expect(foot.text).to include("Website", "Unsubscribe")
  end
end
