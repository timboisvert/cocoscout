# frozen_string_literal: true

require "rails_helper"

# The résumé chooser in the profile editor offered Word files (.doc, .docx),
# which a résumé can't be: the file was refused after it was chosen and named.
RSpec.describe "The profile editor's résumé chooser", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address) }

  it "offers PDF, JPG, and PNG files, says so, and never a Word file" do
    post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" }

    get profile_section_path("resumes")

    chooser = Nokogiri::HTML(response.body).at_css("#resume-file-input")
    expect(chooser["accept"]).to eq(".pdf,.jpg,.jpeg,.png")
    expect(chooser["accept"]).not_to include("doc")
    expect(chooser.parent.text).to include("PDF, JPG, or PNG")
  end
end
