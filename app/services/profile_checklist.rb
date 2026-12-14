# frozen_string_literal: true

# What is left on a performer's page: the list beside their editor ("5 of 7
# done"), each undone step one press from its part of the editor. Seven
# things a visitor looks for, in the order the page shows them. Shown only to
# the performer, in their own editor, and never to an organization.
class ProfileChecklist
  Step = Struct.new(:key, :label, :anchor, :done, keyword_init: true)

  attr_reader :person

  def initialize(person)
    @person = person
  end

  def steps
    @steps ||= [
      step(:headshot, "A headshot", "#headshots", person.profile_headshots.any? { |headshot| headshot.image.attached? }),
      step(:headline, "One line about what you do", "#basic-info", person.headline.present?),
      step(:video, "A reel or a clip", "#videos", person.profile_videos.any?(&:persisted?)),
      step(:bio, "A few words about you", "#bio", ActionController::Base.helpers.strip_tags(person.bio.to_s).strip.present?),
      step(:credit, "A credit", "#performance-history", person.performance_credits.any?(&:persisted?)),
      step(:skills, "Your skills", "#skills", person.profile_skills.any?(&:persisted?)),
      step(:resume, "A résumé", "#resumes", person.profile_resumes.any? { |resume| resume.file.attached? })
    ]
  end

  def done_count = steps.count(&:done)

  def complete? = done_count == steps.size

  # For the bar under the count.
  def percent = (done_count * 100.0 / steps.size).round

  private

  def step(key, label, anchor, done)
    Step.new(key: key, label: label, anchor: anchor, done: done ? true : false)
  end
end
