# frozen_string_literal: true

require "rails_helper"

RSpec.describe DevelopersHelper, type: :helper do
  it "colors JSON keys and values, one line per block" do
    html = helper.highlight_code(%({\n  "id": 4812,\n  "name": "Sketch"\n}), "json")
    expect(html).to include(%(<span class="text-pink-300">&quot;id&quot;</span>))
    expect(html).to include(%(<span class="text-amber-300">4812</span>))
    expect(html).to include(%(<span class="text-emerald-300">&quot;Sketch&quot;</span>))
    expect(html.scan(/class="block /).size).to eq(4)
  end

  it "escapes HTML samples instead of rendering them" do
    html = helper.highlight_code(%(<script src="https://cocoscout.com/tickets/embed.js"></script>), "html")
    expect(html).not_to include("<script")
    expect(html).to include(%(<span class="text-pink-300">&lt;script</span>))
  end

  it "marks the method and path of a request and a curl command's flags" do
    expect(helper.highlight_code("POST /v1/orders", "http")).to include(%(<span class="text-pink-400 font-semibold">POST</span>))
    expect(helper.highlight_code(%(curl https://api.cocoscout.com/v1/shows -H "Authorization: Bearer cs_live_…"), "shell"))
      .to include(%(<span class="text-sky-300">-H</span>))
  end
end
