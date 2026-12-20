# frozen_string_literal: true

FactoryBot.define do
  factory :audition_cycle do
    association :production
    opens_at { 1.day.ago }
    closes_at { 1.week.from_now }
    auditions_by { "in_person" }
    token { SecureRandom.urlsafe_base64(12) }

    trait :video_upload do
      auditions_by { "video" }
    end

    trait :hybrid do
      auditions_by { "choice" }
    end

    trait :by_request do
      auditions_by { "request" }
    end

    trait :self_booked do
      auditions_by { "self_booked" }
    end

    trait :organizations do
      production { nil }
      organization
    end

    trait :upcoming do
      opens_at { 1.day.from_now }
      closes_at { 1.week.from_now }
    end

    trait :closed do
      opens_at { 2.weeks.ago }
      closes_at { 1.week.ago }
    end

    trait :open_ended do
      opens_at { 1.day.ago }
      closes_at { nil }
    end
  end
end
