# frozen_string_literal: true

require "rails_helper"

RSpec.describe ProfileResume, type: :model do
  let(:person) { create(:person) }

  def resume_with(filename, content_type)
    described_class.new(profileable: person, name: "Performance résumé").tap do |resume|
      resume.file.attach(io: StringIO.new("file data"), filename: filename, content_type: content_type)
    end
  end

  it "can be a PDF, a JPG, or a PNG" do
    expect(resume_with("resume.pdf", "application/pdf")).to be_valid
    expect(resume_with("resume.jpg", "image/jpeg")).to be_valid
    expect(resume_with("resume.png", "image/png")).to be_valid
  end

  it "can't be a Word file" do
    resume = resume_with("resume.docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document")

    expect(resume).not_to be_valid
    expect(resume.errors[:file]).to include("must be a PDF, JPG, or PNG file")
  end

  it "offers in the chooser only what it accepts" do
    types = described_class::FILE_EXTENSIONS.map { |extension| Marcel::MimeType.for(name: "resume#{extension}") }

    expect(types).to all(be_in(described_class::CONTENT_TYPES))
  end
end
