# frozen_string_literal: true

require "rails_helper"

RSpec.describe EmailLinks do
  it "writes the pink on a link that names no color" do
    expect(described_class.pink(%(<p><a href="https://x.test/o">View your order</a></p>)))
      .to eq(%(<p><a style="color: #ec4899;" href="https://x.test/o">View your order</a></p>))
  end

  it "adds it to a style that has no color, background-color included" do
    expect(described_class.pink(%(<a href="/a" style="background-color: #fff; font-weight:600">A</a>)))
      .to eq(%(<a href="/a" style="color: #ec4899; background-color: #fff; font-weight:600">A</a>))
  end

  it "leaves a link with its own color alone" do
    button = %(<a href="/a" style="background-color:#ec4899;color:#ffffff">Go</a>)
    muted = %(<a href="/b" style="color: #6b7280;">More</a>)
    expect(described_class.pink(button + muted)).to eq(button + muted)
  end

  it "colors the order link in a buyer's refund email" do
    html = described_class.pink(ContentTemplateService.render_body("ticket_order_refunded", order_url: "https://x.test/o"))
    expect(html).to include(%(<a style="color: #ec4899;" href="https://x.test/o">View your order</a>))
  end
end
