# frozen_string_literal: true

require "rails_helper"

# A sales text's body is rich text, or the plain words it was before
# (Tim, 2026-12-29).
RSpec.describe Sales::Words do
  let(:rich) { %(<div>Hi <strong>Priya</strong>,<br><br>See <a href="https://cocoscout.com/ticketing">the pictures</a> or https://cocoscout.com/l/abc.</div><ul><li>One</li><li>Two</li></ul><script>alert(1)</script><div><a href="javascript:alert(1)">bad</a></div>) }

  it "knows rich text from plain words" do
    expect([ described_class.rich?(rich), described_class.rich?("Hi Priya,\n\nA < B"), described_class.rich?(nil) ]).to eq([ true, false, false ])
  end

  it "keeps plain words exactly as they were, in both parts" do
    plain = "Hi Priya,\n\nSee https://cocoscout.com/ticketing today."
    expect(described_class.text(plain)).to eq(plain)
    expect(described_class.html(plain)).to eq(%(<p style="margin:0 0 14px">Hi Priya,</p><p style="margin:0 0 14px">See <a href="https://cocoscout.com/ticketing">cocoscout.com/ticketing</a> today.</p>))
  end

  it "sends rich text as HTML with only its own tags, and typed addresses as links" do
    html = described_class.html(rich)
    expect(html).to include("<strong>Priya</strong>", %(<a href="https://cocoscout.com/ticketing">the pictures</a>), %(<a href="https://cocoscout.com/l/abc">cocoscout.com/l/abc</a>), "<li>One</li>")
    expect(html).not_to include("<script", "javascript:")
    expect(html).to include("bad")
  end

  it "makes the plain part from rich text: paragraphs, a list as lines, and a link with its address" do
    expect(described_class.text(rich)).to eq("Hi Priya,\n\nSee the pictures (https://cocoscout.com/ticketing) or https://cocoscout.com/l/abc.\n\n- One\n- Two\n\nbad")
  end

  it "opens plain words in the editor as paragraphs, and adds a signature to either kind" do
    expect(described_class.for_editor("Hi <Priya>,\nline two\n\nBye")).to eq("<div>Hi &lt;Priya&gt;,<br>line two</div><div><br></div><div>Bye</div>")
    expect(described_class.join("Hi", "Tim\nCocoScout")).to eq("Hi\n\nTim\nCocoScout")
    expect(described_class.join("<div>Hi</div>", "Tim\nCocoScout")).to eq("<div>Hi</div><div>Tim<br>CocoScout</div>")
    expect([ described_class.blank?("<div><br></div>"), described_class.blank?("<div>x</div>") ]).to eq([ true, false ])
  end
end
