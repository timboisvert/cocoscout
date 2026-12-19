# frozen_string_literal: true

FactoryBot.define do
  factory :audition_request do
    association :audition_cycle
    association :requestable, factory: :person
    # An audition whose video is the audition, or that requires one, needs
    # the link on every request.
    video_url { 'https://youtube.com/watch?v=abc123' if audition_cycle&.video_required? || audition_cycle&.auditions_by_video? }

    trait :with_video do
      video_url { 'https://youtube.com/watch?v=abc123' }
    end
  end
end
