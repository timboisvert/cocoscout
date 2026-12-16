# frozen_string_literal: true

# One thing that happened with a lead: its history, newest first. Emails are
# SalesEmail's own rows, read beside these (Sales::History).
class LeadEvent < ApplicationRecord
  KINDS = %w[added stage note call demo offer link rep import].freeze

  belongs_to :lead
  belongs_to :user, optional: true

  validates :kind, inclusion: { in: KINDS }
end
