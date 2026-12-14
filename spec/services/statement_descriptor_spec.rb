# frozen_string_literal: true

require "rails_helper"

RSpec.describe StatementDescriptor do
  it "fits the whole line in Stripe's 22 characters, counting the separator" do
    expect(described_class::ROOM).to eq(11)
    expect(described_class.statement("Stars & Garters Cabaret and Variety").length).to eq(22)
  end

  it "drops the ampersand, uppercases, and cuts the name to fit" do
    expect(described_class.suffix("Stars & Garters")).to eq("STARS GARTE")
    expect(described_class.statement("Stars & Garters")).to eq("COCOSCOUT* STARS GARTE")
  end

  it "keeps a short name whole" do
    expect(described_class.suffix("Black Sheep")).to eq("BLACK SHEEP")
    expect(described_class.suffix("  the   barn  ")).to eq("THE BARN")
  end

  it "takes a leading The off first when the name doesn't fit" do
    expect(described_class.suffix("The Second City")).to eq("SECOND CITY")
    expect(described_class.suffix("The")).to eq("THE")
  end

  it "takes out what Stripe refuses: quotes, < > \\ *, and anything not Latin" do
    expect(described_class.suffix("Tim's \"Big\" <Show>")).to eq("TIMS BIG SH")
    expect(described_class.suffix("Annie’s*Place\\")).to eq("ANNIES PLAC")
    expect(described_class.suffix("Café Müller")).to eq("CAFE MULLER")
    expect(described_class.suffix("St. Paul-Minneapolis")).to eq("ST PAUL MIN")
    expect(described_class.suffix("劇団 Players")).to eq("PLAYERS")
  end

  it "never leaves a space at the end of the cut" do
    expect(described_class.suffix("Grand Ole Opry House")).to eq("GRAND OLE O")
    expect(described_class.suffix("Westside Ar")).to eq("WESTSIDE AR")
    expect(described_class.suffix("Westside Arts")).to eq("WESTSIDE AR")
    expect(described_class.suffix("Westside   Theatre")).to eq("WESTSIDE TH")
    expect(described_class.suffix("Downtownnn Theatre")).to eq("DOWNTOWNNN")
  end

  it "sends nothing when no letter is left to print, so the statement reads COCOSCOUT" do
    expect(described_class.suffix("1776")).to be_nil
    expect(described_class.suffix("12345678901 Players")).to be_nil
    expect(described_class.suffix("劇団")).to be_nil
    expect(described_class.suffix("")).to be_nil
    expect(described_class.suffix(nil)).to be_nil
    expect(described_class.statement("&&&")).to eq("COCOSCOUT")
  end

  it "gives the parameter to merge into a charge, or none" do
    expect(described_class.params_for(Organization.new(name: "Stars & Garters"))).to eq(statement_descriptor_suffix: "STARS GARTE")
    expect(described_class.params_for(Organization.new(name: "1776"))).to eq({})
    expect(described_class.params_for(nil)).to eq({})
  end

  it "only ever gives what Stripe accepts" do
    [ "Stars & Garters", "O'Malley's \"Pub\" <Bar>", "Ça Ira!", "*** Star ***", "A", "The Theater @ 5th & Main" ].each do |name|
      suffix = described_class.suffix(name)
      expect(suffix.length).to be <= described_class::ROOM
      expect(suffix).to match(/\A[A-Z0-9 ]+\z/)
      expect(suffix).to match(/[A-Z]/)
      expect(suffix).not_to start_with(" ")
      expect(suffix).not_to end_with(" ")
      expect(described_class.statement(name).length).to be <= described_class::LIMIT
    end
  end
end
