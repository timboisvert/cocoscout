# frozen_string_literal: true

require "rails_helper"

# The last three Phase 3 pieces (V1.1 plan §10): the Offset input for the
# days/hours/minutes triplets, the contract money step's payment lines and
# add-a-payment sheet, and the questionnaire responses table as cards on a
# phone.
RSpec.describe "Phase 3 leftovers on a phone", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "opens the contract money step's Add a payment as a sheet on a phone, with pink buttons and 44px removes" do
    contract = create(:contract, organization: org, contractor_name: "Rental Co", status: "draft")
    answer_tickets(contract) # Financials comes after the Tickets step
    get manage_payments_contract_wizard_path(contract)
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    sheet = doc.at_css("[data-payment-sheet]")
    panel = sheet.at_css(".rounded-t-2xl")
    expect(panel["class"]).to include("sm:rounded-xl", "max-h-[90dvh]")
    expect(sheet.at_css(".bg-gradient-to-r.from-pink-500")).to be_present
    expect(sheet.css("button").map(&:text).map(&:squish)).to include("Cancel", "Add payment")
    expect(sheet.css(".bg-red-600")).to be_empty
    expect(Rails.root.join("app/javascript/controllers/contract_payments_controller.js").read).to include("w-11 h-11 sm:w-8 sm:h-8", "data-payment-line")
  end

  it "shows a questionnaire's responses as cards on a phone and the table from md up" do
    questionnaire = create(:questionnaire, production: production)
    question = create(:question, questionable: questionnaire, text: "Favorite color?", question_type: "short_text")
    person = create(:person, name: "Rae Respondent")
    qr = QuestionnaireResponse.create!(questionnaire: questionnaire, respondent: person)
    QuestionnaireAnswer.create!(questionnaire_response: qr, question: question, value: "Blue")

    get manage_responses_table_contacts_questionnaire_path(questionnaire)
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML(response.body)
    card = doc.at_css("[data-response-card]")
    expect(card.text).to include("Rae Respondent", "Favorite color?", "Blue")
    expect(card.parent["class"]).to include("md:hidden")
    expect(doc.at_css("table").ancestors.map { |a| a["class"].to_s }.join(" ")).to include("hidden md:block")
  end
end
