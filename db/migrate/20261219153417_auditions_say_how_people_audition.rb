# frozen_string_literal: true

# An audition says how people audition, as one of five ways (Tim, 2026-12-19),
# where it had two switches and a mode:
#
#   request      Their request is enough: decided from the request, no sessions
#   video        By video: the video is the audition, no sessions
#   in_person    In person: sessions, and the team invites people to them
#   choice       Their choice: each person chooses in person or video
#   self_booked  They choose a session: the form lists the sessions with room
#
# and, for in person, whether a video comes with the request (not asked,
# optional, or required). A person auditioning where they choose says which
# way they chose (auditioning_by).
#
# Today's audition becomes the way it already worked: open mode is
# self_booked; video and in person is choice (a request that sent a video
# chose video, unless it was placed in a session or said which sessions it
# could make: a video could come along with an in-person audition); video
# alone is video; in person with no sessions was already
# decided from its requests (AuditionCycle#decided_from_requests?), so it is
# request. The old columns stay for the release before this one, which reads
# them while this runs, and go in a later release. Runs no app code.
class AuditionsSayHowPeopleAudition < ActiveRecord::Migration[8.1]
  def up
    add_column :audition_cycles, :auditions_by, :string, null: false, default: "in_person"
    add_column :audition_cycles, :video_with_request, :string, null: false, default: "not_asked"
    add_column :audition_requests, :auditioning_by, :string

    execute <<~SQL
      UPDATE audition_cycles SET auditions_by = CASE
        WHEN signup_mode = 'open' THEN 'self_booked'
        WHEN allow_video_submissions AND allow_in_person_auditions THEN 'choice'
        WHEN allow_video_submissions THEN 'video'
        WHEN NOT EXISTS (SELECT 1 FROM audition_sessions s WHERE s.audition_cycle_id = audition_cycles.id) THEN 'request'
        ELSE 'in_person'
      END
    SQL
    execute <<~SQL
      UPDATE audition_requests r SET auditioning_by =
        CASE WHEN COALESCE(r.video_url, '') <> ''
                  AND NOT EXISTS (SELECT 1 FROM auditions a WHERE a.audition_request_id = r.id)
                  AND NOT EXISTS (SELECT 1 FROM audition_session_availabilities v
                                  JOIN audition_sessions s ON s.id = v.audition_session_id
                                  WHERE s.audition_cycle_id = r.audition_cycle_id AND v.status = 1
                                    AND v.available_entity_type = r.requestable_type AND v.available_entity_id = r.requestable_id)
             THEN 'video' ELSE 'in_person' END
      FROM audition_cycles c
      WHERE c.id = r.audition_cycle_id AND c.auditions_by = 'choice'
    SQL
  end

  def down
    remove_column :audition_requests, :auditioning_by
    remove_column :audition_cycles, :video_with_request
    remove_column :audition_cycles, :auditions_by
  end
end
