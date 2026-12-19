# frozen_string_literal: true

# The sign-up waitlist and signing up without an account are taken out (Tim,
# 2026-12-19). Production had never used either: no General Waitlist form, no
# queue, no registration waitlisted or queued, and none of its 1,504
# registrations made without an account.
#
# This only checks. It stops, changing nothing, if a row still uses either, so
# the code that no longer reads them never meets one. The columns stay until
# a later release drops them.
class SignUpWaitlistAndGuestsAreGone < ActiveRecord::Migration[8.1]
  CHECKS = {
    "General Waitlist forms" => "SELECT count(*) FROM sign_up_forms WHERE scope = 'shared_pool'",
    "forms whose team places people" => "SELECT count(*) FROM sign_up_forms WHERE slot_selection_mode = 'admin_assigns'",
    "registrations waitlisted or queued" => "SELECT count(*) FROM sign_up_registrations WHERE status IN ('waitlisted', 'queued')",
    "registrations without an account" => "SELECT count(*) FROM sign_up_registrations WHERE person_id IS NULL AND status <> 'cancelled'"
  }.freeze

  def up
    found = CHECKS.filter_map { |words, sql| n = select_value(sql).to_i; "  #{words}: #{n}" if n.positive? }
    return if found.empty?

    raise ActiveRecord::MigrationError, <<~MESSAGE
      The sign-up waitlist and sign-ups without an account are still in use:
      #{found.join("\n")}
      Move or cancel them first, then run this again.
    MESSAGE
  end

  def down; end
end
