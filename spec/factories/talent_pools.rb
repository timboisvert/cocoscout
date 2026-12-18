# frozen_string_literal: true

FactoryBot.define do
  factory :talent_pool do
    association :production
    sequence(:name) { |n| "Talent Pool #{n}" }

    # The organization's, for any production to cast from.
    trait :for_any do
      production { nil }
      organization
      any_production { true }
    end
  end
end
