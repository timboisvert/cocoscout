# frozen_string_literal: true

# A Form 1099-NEC an organization will send one of its contractors for a
# given tax year. Generated as a draft (year's earnings + snapshot of the
# person's W-9 + snapshot of the org's payer info), reviewed by the payer,
# marked delivered when the recipient copy goes out, and marked filed by hand
# once the manager has filed it with the IRS.
class TaxForm1099 < ApplicationRecord
  self.table_name = "tax_form_1099s"

  # draft      → generated, editable
  # ready      → payer confirmed the numbers look right; recipient copy queued
  # delivered  → recipient copy sent (email or paper)
  # filed      → sent to the IRS (manually recorded)
  # corrected  → a newer form supersedes this one (see corrects_id)
  # void       → cancelled before delivery
  STATUSES = %w[draft ready delivered filed corrected void].freeze
  EDITABLE_STATUSES = %w[draft ready].freeze

  belongs_to :organization
  belongs_to :person
  belongs_to :w9_submission, optional: true
  belongs_to :corrects, class_name: "TaxForm1099", optional: true
  belongs_to :generated_by, class_name: "User", optional: true
  has_many :corrections, class_name: "TaxForm1099", foreign_key: :corrects_id, dependent: :nullify

  validates :tax_year, numericality: { greater_than: 2020, less_than: 2100 }
  validates :status, inclusion: { in: STATUSES }
  validates :nec_box1_cents, :federal_withheld_cents, :adjustment_cents, :tips_cents,
            numericality: { only_integer: true }

  scope :for_year, ->(year) { where(tax_year: year) }
  scope :current, -> { where(status: %w[draft ready delivered filed]) }
  scope :not_void, -> { where.not(status: %w[void corrected]) }

  # Payment thresholds for reporting on the 1099-NEC. Legal changes: $600 for
  # payments made through 2025, $2,000 for payments made 2026 and later,
  # indexed for inflation starting 2027 (put this here so a future indexed
  # number is a one-line change).
  NEC_THRESHOLDS = { 2024 => 600_00, 2025 => 600_00, 2026 => 2_000_00 }.freeze

  def self.threshold_cents(year)
    NEC_THRESHOLDS[year] || NEC_THRESHOLDS[NEC_THRESHOLDS.keys.max]
  end

  # Line 1 amount actually reported to the IRS: computed earnings + payer's
  # optional adjustment (money settled outside CocoScout the manager wants to
  # add or remove). Rounded to the nearest dollar on the box, but stored as cents.
  def reported_box1_cents
    nec_box1_cents + adjustment_cents
  end

  # The form shows tips on their own from this tax year (P.L. 119-21).
  TIPS_FROM_YEAR = 2026

  def reports_tips?
    tax_year.to_i >= TIPS_FROM_YEAR
  end

  # Box 1b: the part of box 1a that was tips, paid to them on payout runs.
  # Never more than box 1a itself, which an adjustment can take below it.
  def reported_tips_cents
    return 0 unless reports_tips?

    tips_cents.clamp(0, [ reported_box1_cents, 0 ].max)
  end

  # Box 1c: what they were tipped for, in the IRS's codes.
  def reported_tip_codes
    reported_tips_cents.positive? ? tip_occupation_codes : []
  end

  # Tips can't be reported without the occupation they were earned in.
  def needs_tip_occupation?
    reported_tips_cents.positive? && tip_occupation_codes.empty?
  end

  def under_threshold?
    reported_box1_cents < self.class.threshold_cents(tax_year)
  end

  def editable?
    EDITABLE_STATUSES.include?(status)
  end

  def masked_recipient_tin
    prefix = recipient_tin_type == "ein" ? "••-•••" : "•••-••-"
    "#{prefix}#{recipient_tin_last4}"
  end

  # The payer's whole EIN, read from the organization's payer details: the
  # form keeps only its last four, and neither the person's copy (Pub. 1179)
  # nor what is filed can hide any of it.
  def payer_ein
    organization.tax_setting&.ein.to_s
  end

  def formatted_payer_ein
    payer_ein.length == 9 ? "#{payer_ein[0, 2]}-#{payer_ein[2..]}" : "••-•••#{payer_ein_last4}"
  end

  def recipient_address_lines
    [ recipient_address_line1, recipient_address_line2 ].compact_blank + [ "#{recipient_city}, #{recipient_state} #{recipient_zip}" ]
  end

  def payer_address_lines
    [ payer_address_line1, payer_address_line2 ].compact_blank + [ "#{payer_city}, #{payer_state} #{payer_zip}" ]
  end

  # Build the year's drafts from computed earnings: one for everyone paid at
  # or over the year's line whose W-9 doesn't say corporation (Tim,
  # 2026-11-28: creating used to draft one for everyone paid anything, 148 of
  # them where 8 were needed). Idempotent: a person who already has a form
  # for the year keeps it (its amount and W-9 snapshot are refreshed IF the
  # form is still editable). Corrected/void/delivered/filed forms are left
  # alone: a correction is a new form.
  #
  # person_id: only that person. anyway: true creates theirs even below the
  # line or for a corporation ("Create a 1099 anyway" on the person's page).
  def self.generate_for_year!(organization:, tax_year:, generated_by: nil, person_id: nil, anyway: false)
    payer = organization.tax_setting
    raise ArgumentError, "add your payer details before generating 1099s" unless payer&.ready_for_1099s?

    # Everyone the organization paid personally this year: staff, performers,
    # contract people and instructors (Tim, 2026-11-22), each with their
    # current W-9 here, whoever they were paid as.
    earnings = Tax::YearEarnings.for(organization, tax_year)
    earnings = earnings.slice(person_id.to_i) if person_id
    people = Person.where(id: earnings.keys).index_by(&:id)
    staff_names = organization.organization_staff_members.where(person_id: earnings.keys).index_by(&:person_id)
    w9s = current_w9s(organization, earnings.keys)
    # What each person was tipped for last year is where this year's starts.
    last_codes = organization.tax_form_1099s.not_void.where(person_id: earnings.keys, tax_year: tax_year - 1).order(:id)
                             .pluck(:person_id, :tip_occupation_codes).to_h
    line_cents = threshold_cents(tax_year)

    generated = []
    earnings.each do |id, result|
      person = people[id]
      next if person.nil? || result.net_cents <= 0

      w9 = w9s[id]
      name = staff_names[id]&.display_name || person.name
      # A voided draft doesn't stand in the way of a new one.
      form = organization.tax_form_1099s.where(person_id: id, tax_year: tax_year, corrects_id: nil).where.not(status: "void").order(:id).last ||
             organization.tax_form_1099s.new(person_id: id, tax_year: tax_year)

      if form.new_record?
        next unless anyway || (result.net_cents >= line_cents && !w9&.corporation?)

        form.nec_box1_cents = result.net_cents
        form.tips_cents = result.tips_cents.to_i
        form.tip_occupation_codes = last_codes[id] || []
        form.generated_by ||= generated_by
        snapshot_recipient_from(form, w9: w9, name: name)
        snapshot_payer_from(form, payer)
        form.status = "draft"
        form.save!
        generated << form
      elsif form.editable?
        # Refresh amount and W-9 snapshot for drafts still being tuned; leave
        # anything delivered/filed frozen.
        form.nec_box1_cents = result.net_cents
        form.tips_cents = result.tips_cents.to_i
        form.generated_by ||= generated_by
        snapshot_payer_from(form, payer)
        snapshot_recipient_from(form, w9: w9, name: name) if w9 && form.recipient_snapshot_stale?(w9)
        # A reviewed form whose amount or W-9 changed is reviewed again.
        form.status = "draft" if form.status == "ready" && (form.changed & %w[nec_box1_cents tips_cents w9_submission_id recipient_e_delivery_consented]).any?
        form.save! if form.changed?
        generated << form
      end
    end
    generated
  end

  # { person_id => their current W-9 at this organization }.
  def self.current_w9s(organization, person_ids)
    organization.w9_submissions.current.where(person_id: person_ids).order(:signed_at).index_by(&:person_id)
  end

  def self.snapshot_recipient_from(form, w9:, name:)
    if w9
      form.assign_attributes(
        w9_submission: w9,
        recipient_name: w9.legal_name,
        recipient_business_name: w9.business_name,
        recipient_tin_type: w9.tin_type,
        recipient_tin_last4: w9.tin_last4,
        recipient_address_line1: w9.address_line1,
        recipient_address_line2: w9.address_line2,
        recipient_city: w9.city,
        recipient_state: w9.state,
        recipient_zip: w9.zip,
        recipient_e_delivery_consented: w9.e_delivery_consented?
      )
    else
      # No W-9 on file: still generate the draft so it shows up on the Taxes
      # page as blocked. TIN last four is zeroed; the form can't be sent this
      # way, but the payer will see it needs a W-9.
      form.assign_attributes(
        w9_submission: nil,
        recipient_name: name,
        recipient_tin_type: "ssn",
        recipient_tin_last4: "0000",
        recipient_address_line1: "—",
        recipient_city: "—",
        recipient_state: "—",
        recipient_zip: "00000",
        recipient_e_delivery_consented: false
      )
    end
  end

  def self.snapshot_payer_from(form, payer)
    form.assign_attributes(
      payer_name: payer.legal_name.to_s,
      payer_ein_last4: payer.ein_last4.to_s,
      payer_address_line1: payer.address_line1.to_s,
      payer_address_line2: payer.address_line2,
      payer_city: payer.city.to_s,
      payer_state: payer.state.to_s,
      payer_zip: payer.zip.to_s,
      payer_phone: payer.phone
    )
  end

  # True when the form has enough real data to go out: a W-9 with a real TIN.
  # (A form below the year's line exists only because a manager chose to
  # create it, so the line doesn't hold it back.)
  def deliverable?
    w9_submission_id.present? && recipient_tin_last4 != "0000"
  end

  # The recipient agreed on their W-9 to get their 1099 electronically. Without
  # that, the copy is never emailed: it is printed and mailed (Tim, 2026-11-28).
  def electronic_delivery?
    deliverable? && recipient_e_delivery_consented?
  end

  # The W-9 this draft was built from is no longer the person's current one,
  # or says something different about delivery.
  def recipient_snapshot_stale?(w9)
    w9.id != w9_submission_id || w9.e_delivery_consented? != recipient_e_delivery_consented?
  end

  # Where the form stands, for the Taxes pages:
  # :waiting_on_w9, :to_review, :ready_to_send, :ready_to_mail, :sent,
  # :mailed, :filed, :corrected, or :void.
  def stage
    case status
    when "draft" then deliverable? ? :to_review : :waiting_on_w9
    when "ready" then electronic_delivery? ? :ready_to_send : :ready_to_mail
    when "delivered" then recipient_e_delivery_consented? ? :sent : :mailed
    when "filed" then :filed
    when "corrected" then :corrected
    else :void
    end
  end

  # Mark this form ready to send. Doesn't send anything; queues it into the
  # "delivered" bucket instead once the recipient copy actually goes out.
  def mark_ready!
    update!(status: "ready")
  end

  def mark_delivered!
    update!(status: "delivered", delivered_at: Time.current)
  end

  def mark_filed!(reference: nil, notes: nil)
    update!(status: "filed", filed_at: Time.current, filing_reference: reference.presence, filing_notes: notes.presence)
  end

  def void!
    update!(status: "void")
  end
end
