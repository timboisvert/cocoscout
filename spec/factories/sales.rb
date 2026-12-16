# frozen_string_literal: true

# Made-up organizations and people only: the real lead sheet is never here.
FactoryBot.define do
  factory :sales_rep do
    name { "Andie Wonnacott" }
  end

  factory :sales_program do
    sequence(:key) { |n| "program_#{n}" }
    name { "Comedy, improv, cabaret, and burlesque" }
    starts_on { Date.new(2027, 1, 5) }
  end

  factory :lead do
    name { "The Lantern Room" }
    city { "Millbrook" }
    state { "NC" }
    kind { "Comedy club" }
    transient { email { "hello@lanternroom.example" } }
    after(:create) { |lead, context| lead.lead_contacts.create!(name: "Priya Nair", email: context.email, main: true) if context.email }
  end
end
