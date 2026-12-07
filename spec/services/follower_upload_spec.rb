# frozen_string_literal: true

require "rails_helper"

# A spreadsheet of followers, read into the entries a paste makes
# (newsletters plan, step 8).
RSpec.describe FollowerUpload do
  def upload(text, filename: "people.csv") = described_class.new(text, filename: filename)

  it "reads a CSV with headings, guesses the columns, and makes one entry per address" do
    file = upload("First Name,Last Name,Email Address,City\nRosa,Delgado,Rosa@Example.com,Chicago\nTom,Kwan,tkwan@example.com,Evanston\n,,rosa@example.com,\n,,,\nNo,Email,not-an-address,Skokie\n")
    expect(file).to be_header
    expect(file.headers).to eq([ "First Name", "Last Name", "Email Address", "City" ])
    expect(file.rows.size).to eq(4)
    columns = file.guess
    expect(columns.to_h).to eq(email: 2, name: nil, first_name: 0, last_name: 1)
    entries = file.entries(columns)
    expect(entries.map { |entry| [ entry.name, entry.email, entry.status ] }).to eq([
      [ "Rosa Delgado", "rosa@example.com", nil ], [ "Tom Kwan", "tkwan@example.com", nil ], [ "No Email", "not-an-address", "invalid" ]
    ])
  end

  it "reads a file with no heading row, a whole-name column, tabs, and semicolons" do
    file = upload("Rosa Delgado\trosa@example.com\nTom Kwan\ttkwan@example.com\n", filename: "people.tsv")
    expect(file).not_to be_header
    expect(file.headers).to eq([ "Column A", "Column B" ])
    expect(file.guess.to_h).to eq(email: 1, name: 0, first_name: nil, last_name: nil)
    expect(file.entries(file.guess).map(&:name)).to eq([ "Rosa Delgado", "Tom Kwan" ])

    semicolons = upload("Name;E-mail\nRosa Delgado;rosa@example.com\n")
    expect(semicolons.guess.to_h).to include(email: 1, name: 0)
  end

  it "reads a file saved by Excel on Windows" do
    file = upload("Name,Email\nZo\xEB Renard,zoe@example.com\n".b)
    expect(file.entries(file.guess).sole.name).to eq("Zoë Renard")
  end

  it "says what is wrong with a file it can't use" do
    expect { upload("PK\u0003\u0004rest".b, filename: "people.csv") }.to raise_error(described_class::Error, /Excel file/)
    expect { upload("a,b\n", filename: "people.xlsx") }.to raise_error(described_class::Error, /Save As/)
    expect { upload("") }.to raise_error(described_class::Error, "That file has nothing in it.")
    expect { upload("Name,Email\n") }.to raise_error(described_class::Error, "That file has a heading row and nobody under it.")
    stub_const("FollowerUpload::MAX_ROWS", 2)
    expect { upload("a@example.com\nb@example.com\nc@example.com\n") }.to raise_error(described_class::Error, /more than 2 rows/)
    file = upload("Name,Phone\nRosa,555\n")
    expect(file.guess.email).to be_nil
    expect { file.entries(file.guess) }.to raise_error(described_class::Error, "Choose the column that holds the email addresses.")
  end
end
