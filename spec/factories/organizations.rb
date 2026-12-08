# frozen_string_literal: true

FactoryBot.define do
  factory :organization do
    sequence(:name) { |n| "Pro #{n}" }
    association :owner, factory: :user
    # Books' categories are set up (BooksCategorySetup); a spec of the setup
    # itself passes nil.
    books_categories_set_up_at { Time.current }

    # On the Pro plan (via comp) — unlocks the paid modules and removes the
    # monthly event cap. Use in specs that exercise Money/Staffing/Documents/
    # Auditions/Casting Table, which are gated to Pro.
    # A section shows by use (OpenSections): this is an organization that
    # uses every one, so each opens in full. A spec about a Pro organization
    # that hasn't started a section passes `started_sections: []`.
    trait :pro do
      comped_indefinitely { true }
      started_sections { OpenSections::SECTIONS.map(&:to_s) }
    end
  end
end
