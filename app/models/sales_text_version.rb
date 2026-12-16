# frozen_string_literal: true

# How a sales text read before someone changed it, with who and when, so any
# version can be brought back (Sales::Texts).
class SalesTextVersion < ApplicationRecord
  belongs_to :content_template
  belongs_to :user, optional: true
end
