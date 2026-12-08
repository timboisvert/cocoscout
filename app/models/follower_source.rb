# frozen_string_literal: true

# One way a follower arrived or bought: tickets at checkout, added by hand,
# pasted, from Contacts, or added by a producer a list is shared with. The
# "where they came from" on every list, and what segments read.
class FollowerSource < ApplicationRecord
  # api: added by a tool through the API (POST /v1/followers).
  # page: followed from the organization's own ticket page, after confirming
  # the address by email (TicketPageFollow; Newsletters, step 2).
  # course: registered for a course on its sign-up page (FollowCourseStudentJob).
  # signup: joined on a list's own sign-up page or the form on the
  # organization's website, after confirming the address (FollowerSignup).
  # upload: added from a spreadsheet (FollowerUpload); added by hand, as a
  # paste is.
  KINDS = %w[checkout manual paste contacts added_by_share shared api page course signup upload].freeze

  belongs_to :follower
  belongs_to :production, optional: true
  belongs_to :show, optional: true
  belongs_to :ticket_order, optional: true
  belongs_to :course_registration, optional: true
  belongs_to :mailing_list, optional: true
  belongs_to :added_by_person, class_name: "Person", optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :occurred_at, presence: true

  scope :tickets, -> { where(kind: "checkout") }

  # For someone another organization's ticket sales brought (kind "shared"):
  # the organization whose checkout they ticked the box at.
  def from_organization
    return nil unless kind == "shared" && mailing_list

    (mailing_list.source_list || mailing_list).organization
  end

  # "Tickets · Laugh-Along, Live! · Oct 17", "Added by Dan Feltey · Sep 30".
  # viewer: the Person reading it, so their own additions say "Added by you".
  def label(viewer: nil)
    date = occurred_at.strftime("%b %-d")
    case kind
    when "checkout"
      [ "Tickets", production&.name, date ].compact.join(" · ")
    when "course"
      [ "Course", production&.name, date ].compact.join(" · ")
    when "added_by_share"
      who = added_by_person && viewer && added_by_person_id == viewer.id ? "you" : added_by_person&.name
      [ "Added by #{who || 'a producer'}", date ].join(" · ")
    when "contacts"
      [ "From Contacts", date ].join(" · ")
    when "api"
      [ "Added by a connected tool", date ].join(" · ")
    when "page"
      [ "From your ticket page", date ].join(" · ")
    when "signup"
      [ "From your sign-up page", date ].join(" · ")
    when "upload"
      who = added_by_person && viewer && added_by_person_id == viewer.id ? "you" : added_by_person&.name
      [ "From a spreadsheet#{" #{who} uploaded" if who}", date ].join(" · ")
    when "shared"
      # Shared through a contract by the organization that sold the tickets.
      # The seller's box (or, before the lists moved, the copy of it).
      [ "From #{from_organization&.name || 'another organization'}", date ].join(" · ")
    else
      who = added_by_person && viewer && added_by_person_id == viewer.id ? "you" : added_by_person&.name
      [ who ? "Added by #{who}" : "Added by hand", date ].join(" · ")
    end
  end
end
