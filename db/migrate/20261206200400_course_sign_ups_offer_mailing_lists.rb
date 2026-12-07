# frozen_string_literal: true

# Newsletters, step 1, item 7 (Tim, 2026-12-06: "Yes, draw it", then "build
# it now"): a course's sign-up page offers the mailing list boxes a ticket
# checkout does. The organization's own box, and for a run tied to a live
# contract, the contractor's: the course's producer, not its instructor
# (Tim: "it's not the teacher. It's the course producer it should show").
#
#   course_registrations.follow_list_ids         the boxes ticked, kept
#                                                while the spot is held;
#                                                empty until they answer
#   follower_sources.course_registration_id      "Registered for ..." on a
#                                                follower, once each
#
# The first-time notification for a contractor whose box is on a course's
# sign-up page has its own words, a seeded template.
class CourseSignUpsOfferMailingLists < ActiveRecord::Migration[8.1]
  KEYS = %w[mailing_list_offered_course].freeze

  def up
    add_column :course_registrations, :follow_list_ids, :jsonb
    add_column :follower_sources, :course_registration_id, :bigint
    add_index :follower_sources, %i[follower_id course_registration_id], unique: true, where: "course_registration_id IS NOT NULL",
                                                                         name: "index_follower_sources_one_per_registration"
    FollowerTemplates.ensure!(keys: KEYS)
  end

  def down
    remove_index :follower_sources, name: "index_follower_sources_one_per_registration"
    remove_column :follower_sources, :course_registration_id
    remove_column :course_registrations, :follow_list_ids
    ContentTemplate.where(key: KEYS).delete_all
  end
end
