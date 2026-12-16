# frozen_string_literal: true

# One email with a lead, in either direction. The program's four are
# "program"; what a rep wrote from the lead's page is an "answer"; a reply,
# an automatic answer, and a bounce came in from the rep's inbox.
#
# The words of a program email are worked out as it goes out, so a text
# changed in Sales changes every email not yet sent. A first email someone
# approved keeps the words they approved. Every sent one keeps its own.
class SalesEmail < ApplicationRecord
  KINDS = %w[program answer received automatic bounce].freeze
  # waiting: a follow-up, due on its day. approved: a first email a person
  # read. held: something to look at first. stopped: it never goes out.
  STATUSES = %w[draft waiting approved held sending sent failed stopped skipped came_in].freeze
  WAITING = %w[waiting approved held].freeze

  belongs_to :lead
  belongs_to :sales_rep, optional: true
  belongs_to :approved_by, class_name: "User", optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }

  scope :program, -> { where(kind: "program") }
  scope :sent, -> { where(status: "sent") }
  scope :to_answer, -> { where(kind: "received", answered_at: nil) }
  scope :newest, -> { order(sent_at: :desc, id: :desc) }

  def sent? = status == "sent"
  def first? = kind == "program" && step == 1
  def came_in? = status == "came_in"
end
