# frozen_string_literal: true

# Stipends are pay: setting them up and changing them (and their rules) is
# the owner's and managers' (ensure_owner_or_manager_only); a role that views
# Staffing, such as Bookkeeper, sees them.
module StipendsHelper
  def can_change_stipends?
    Current.user&.superadmin? || Current.organization&.manageable_by?(Current.user) || false
  end

  STIPEND_INPUT = "block w-full px-3 py-2.5 bg-white border border-gray-300 rounded-lg shadow-sm text-gray-900 placeholder-gray-400 focus:outline-none focus:ring-2 focus:ring-pink-500 focus:border-pink-500 transition"

  # extra "w-auto ..." makes it sit inline with words around it.
  def stipend_input_class(extra = nil)
    base = extra.to_s.include?("w-auto") ? STIPEND_INPUT.sub("block w-full", "inline-block") : STIPEND_INPUT
    [ base, extra ].compact.join(" ")
  end

  # A choice's value on a stipend, in the rules' words ("approval" is a
  # boolean on the stipend).
  def stipend_choice_value(stipend, choice)
    choice == "approval" ? (stipend.approval_required? ? "required" : "none") : stipend.public_send(choice)
  end

  def stipend_money(cents)
    number_to_currency(cents.to_i / 100.0)
  end

  STIPEND_STATE_TONES = {
    paid: "bg-green-100 text-green-800", paid_offline: "bg-green-100 text-green-800", skipped: "bg-gray-100 text-gray-600",
    on_run: "bg-pink-100 text-pink-800", waiting_on_approval: "bg-amber-100 text-amber-800",
    waiting_on_report: "bg-amber-100 text-amber-800", requested: "bg-gray-100 text-gray-600", upcoming: "bg-gray-100 text-gray-600"
  }.freeze

  def stipend_state_pill(payment)
    tone = STIPEND_STATE_TONES.fetch(payment.state, "bg-gray-100 text-gray-600")
    tag.span(payment.state_words, class: "inline-block text-xs font-semibold px-2.5 py-0.5 rounded-full whitespace-nowrap #{tone}")
  end
end
