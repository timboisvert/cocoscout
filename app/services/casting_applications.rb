# frozen_string_literal: true

# What people answered when they asked to audition or signed up, read while
# casting them. `productions` are the ones whoever is casting can open, and
# what was sent to `first` (the production being cast) comes before the rest.
class CastingApplications
  # What the team calls it: an audition request where auditions are in
  # person, an audition where they are sent as video, and a sign-up.
  Application = Struct.new(:title, :production_id, :cycle_id, :request_id, :form_id, :pairs, :called, keyword_init: true)
  # A file has no words to show.
  WITHOUT_WORDS = %w[file_upload].freeze

  def self.words(answer)
    Array(answer.value_as_array).map { |value| value.to_s.strip }.compact_blank.to_sentence
  rescue StandardError
    # An answer stored in a shape its question's type can't read is shown as it was written
    answer.value.to_s.strip
  end

  # One answer read with no question above it: a bare "Yes" says nothing, so
  # it brings its question along.
  def self.alone(answer)
    words = words(answer)
    return if words.blank?

    answer.question.question_type == "yesno" ? "#{answer.question.text} #{words.capitalize}" : "“#{words}”"
  end

  def initialize(productions:, first:)
    @production_ids = productions.map(&:id)
    @first = first
  end

  # { person_id => ["I have 5 to 8 minutes of material."] }: the answers to
  # questions marked "Show when casting", from each person's latest.
  def shown(person_ids)
    answers = Answer.includes(:question, audition_request: :audition_cycle, sign_up_registration: {}).joins(:question)
                    .where(questions: { show_when_casting: true }).where.not(questions: { question_type: WITHOUT_WORDS })
                    .where(id: [ *asked(person_ids).joins(:answers).pluck("answers.id"), *signed_up(person_ids).joins(:answers).pluck("answers.id") ])
    answers.group_by { |answer| (answer.audition_request&.requestable_id || answer.sign_up_registration.person_id) }.transform_values do |theirs|
      _, latest = theirs.group_by { |answer| answer.audition_request || answer.sign_up_registration }.max_by { |sent, _| rank(sent) }
      latest.sort_by { |answer| [ answer.question.position || 0, answer.question_id ] }.filter_map { |answer| self.class.alone(answer) }
    end
  end

  # Everything the person answered, the latest time they did.
  def latest(person)
    sent = [ *asked([ person.id ]).includes(:audition_cycle), *signed_up([ person.id ]) ].max_by { |one| rank(one) }
    return unless sent

    pairs = sent.answers.includes(:question).reject { |answer| WITHOUT_WORDS.include?(answer.question.question_type) }
                .sort_by { |answer| [ answer.question.position || 0, answer.question_id ] }
                .filter_map { |answer| (words = self.class.words(answer).presence) && [ answer.question.text, words ] }
    if sent.is_a?(AuditionRequest)
      Application.new(title: "Auditions, #{sent.created_at.strftime('%B %Y')}", production_id: production_of(sent), cycle_id: sent.audition_cycle_id, request_id: sent.id, pairs: pairs,
                      called: sent.audition_cycle&.video_upload? ? "audition" : "audition request")
    else
      form = form_of(sent)
      Application.new(title: "#{form.name}, #{sent.created_at.strftime('%B %Y')}", production_id: form.production_id, form_id: form.id, pairs: pairs, called: "sign-up")
    end
  end

  private

  def asked(person_ids)
    AuditionRequest.joins(:audition_cycle).where(requestable_type: "Person", requestable_id: person_ids, audition_cycles: { production_id: @production_ids })
  end

  # Only the sign-ups that answered something: a spot taken says nothing here.
  def signed_up(person_ids)
    forms = SignUpForm.where(production_id: @production_ids).select(:id)
    SignUpRegistration.active.where(person_id: person_ids)
                      .where(id: Answer.joins(:question).where(questions: { questionable_type: "SignUpForm", questionable_id: forms }).select(:sign_up_registration_id))
  end

  def rank(sent) = [ production_of(sent) == @first.id ? 1 : 0, sent.created_at ]

  def production_of(sent)
    sent.is_a?(AuditionRequest) ? sent.audition_cycle.production_id : form_of(sent).production_id
  end

  def form_of(registration) = registration.answers.first.question.questionable
end
