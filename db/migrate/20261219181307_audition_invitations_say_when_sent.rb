# frozen_string_literal: true

# A person put in an audition session is invited only when Notify sends it
# (Tim, 2026-12-19): each audition says when its invitation went. Today's
# invitations went out together, when a manager finalized them; those are
# sent. A session someone booked themselves needs no invitation.
#
# An audition for the whole organization has no production, so the access
# needs its people write for it name none. Runs no app code.
class AuditionInvitationsSayWhenSent < ActiveRecord::Migration[8.1]
  def up
    add_column :auditions, :invited_at, :datetime
    execute <<~SQL
      UPDATE auditions a SET invited_at = COALESCE(r.invitation_notification_sent_at, a.created_at)
      FROM audition_requests r JOIN audition_cycles c ON c.id = r.audition_cycle_id
      WHERE r.id = a.audition_request_id
        AND (c.finalize_audition_invitations OR c.auditions_by = 'self_booked')
    SQL
    change_column_null :access_needs, :production_id, true
  end

  def down
    remove_column :auditions, :invited_at
  end
end
