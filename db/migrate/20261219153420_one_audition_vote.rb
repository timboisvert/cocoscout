# frozen_string_literal: true

# One vote per reviewer per person (Tim, 2026-12-19): the vote on an audition
# request is kept after they audition, and the second vote, on the in-person
# audition, folds into it. Production held 3 audition votes on 2026-12-19,
# each the same as that reviewer's request vote. One a reviewer cast only on
# the audition becomes their request vote; where they cast both, the later
# one stands. The audition_votes table stays for the release before this one
# and goes in a later release. Runs no app code.
#
# One reviewer who voted at two sittings of the same request keeps the
# later vote: the rows are made one per request and reviewer before they
# are written, or the write would stop on the second.
class OneAuditionVote < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      INSERT INTO audition_request_votes (audition_request_id, user_id, vote, comment, created_at, updated_at)
      SELECT DISTINCT ON (a.audition_request_id, v.user_id)
             a.audition_request_id, v.user_id, v.vote, v.comment, v.created_at, v.updated_at
      FROM audition_votes v JOIN auditions a ON a.id = v.audition_id
      WHERE a.audition_request_id IS NOT NULL
      ORDER BY a.audition_request_id, v.user_id, v.updated_at DESC
      ON CONFLICT (audition_request_id, user_id) DO UPDATE
        SET vote = EXCLUDED.vote,
            comment = COALESCE(NULLIF(EXCLUDED.comment, ''), audition_request_votes.comment),
            updated_at = EXCLUDED.updated_at
        WHERE EXCLUDED.updated_at > audition_request_votes.updated_at
    SQL
  end

  def down; end
end
