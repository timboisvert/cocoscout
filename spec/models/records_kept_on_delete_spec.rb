# frozen_string_literal: true

require "rails_helper"

# Three deletes found by reading the code for the copy review (2026-12-31):
# each either raised at the database or took a record of work with it.
RSpec.describe "What a delete takes with it, and what it leaves" do
  let(:organization) { create(:organization) }
  let(:production) { create(:production, organization: organization) }
  let(:person) { create(:person) }

  describe "a Contacts questionnaire question" do
    it "goes with the answers people gave to it" do
      questionnaire = create(:questionnaire, production: production, organization: organization)
      question = create(:question, questionable: questionnaire)
      response = QuestionnaireResponse.create!(questionnaire: questionnaire, respondent: person)
      answer = QuestionnaireAnswer.create!(questionnaire_response: response, question: question, value: "Blue")

      expect { question.destroy! }.not_to raise_error
      expect(QuestionnaireAnswer.exists?(answer.id)).to be(false)
      expect(QuestionnaireResponse.exists?(response.id)).to be(true)
    end
  end

  describe "a performer agreement template" do
    let(:template) { AgreementTemplate.create!(organization: organization, name: "Performer agreement", content: "You agree to perform.") }

    it "stays once someone has signed it" do
      AgreementSignature.create!(person: person, production: production, agreement_template: template,
                                 signed_at: Time.current, content_snapshot: "The agreement as signed.")

      expect(template.destroy).to be(false)
      expect(AgreementTemplate.exists?(template.id)).to be(true)
    end

    it "is deleted when it was only requested, and the request stands without it" do
      request = AgreementRequest.create!(production: production, person: person, agreement_template: template, sent_at: Time.current)

      expect(template.destroy).to be_truthy
      expect(request.reload.agreement_template_id).to be_nil
    end
  end

  describe "a shift assignment's hours" do
    let(:shift) { create(:shift, organization: organization) }
    let(:assignment) { shift.shift_assignments.create!(person: person, position: 1) }

    def entry!(**attrs)
      create(:staff_time_entry, organization: organization, person: person, shift_assignment: assignment,
                                source: "shift", hours: 5, **attrs)
    end

    it "keeps approved hours, standing without the assignment" do
      entry = entry!(approved_at: Time.current)

      assignment.destroy!
      expect(entry.reload).to have_attributes(shift_assignment_id: nil, hours: 5)
      expect(entry).to be_approved
    end

    it "keeps hours marked paid outside CocoScout" do
      entry = entry!(offline_paid_at: Time.current)

      assignment.destroy!
      expect(entry.reload.shift_assignment_id).to be_nil
    end

    it "takes hours still waiting for review with it" do
      entry = entry!

      assignment.destroy!
      expect(StaffTimeEntry.exists?(entry.id)).to be(false)
    end
  end
end
