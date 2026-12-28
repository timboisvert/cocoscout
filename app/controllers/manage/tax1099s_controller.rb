# frozen_string_literal: true

module Manage
  # Money → Taxes → 1099s and W-9s (Tim, 2026-11-28): everyone the
  # organization paid in a tax year on one list, sorted by who needs a 1099,
  # with each person's own page behind it. One person gets one 1099 for all
  # their pay (staff pay, show pay, contract payments, class pay), so the
  # 1099s live here, for everyone, and Staffing → Taxes only collects the
  # staff's W-9s. It shows tax ID numbers, so it is the owner's and the
  # managers'.
  class Tax1099sController < Manage::ManageController
    before_action :ensure_org_owner_or_manager
    before_action :set_tax_year
    before_action :set_form, only: %i[form recipient_copy update review deliver mark_mailed mark_filed correct void]
    before_action :set_person_row, only: %i[person create_form request_w9 w9]
    # A notice to a manager about something just done isn't true any more.
    after_action -> { Form1099Notices.retract(Current.organization) }, unless: -> { request.get? || request.head? }

    PAID_AS = %w[staff show contract instructor].freeze

    def index
      @tax_setting = Current.organization.tax_setting
      @tax_years = tax_year_options
      @roster = Tax::YearRoster.new(Current.organization, @tax_year)
      @paid_as = params[:paid_as].presence_in(PAID_AS)&.to_sym
      keep = ->(rows) { @paid_as ? rows.select { |row| row.kinds.include?(@paid_as) } : rows }
      @needs = keep.call(@roster.needs)
      @close = keep.call(@roster.close)
      @none = keep.call(@roster.none)
      @year_closed = year_closed?
      @due_date = Tax::Calendar.nec_due_date(@tax_year)
      # The rows drawn with a picture: everyone who needs a 1099, and the
      # first few who are close.
      ActiveRecord::Associations::Preloader.new(records: (@needs + @close.first(5)).map(&:person),
                                                associations: Manage::StaffingController::HEADSHOT_PRELOAD).call
    end

    # One person's year: the amount that goes on the 1099 and every payment
    # behind it, the W-9, and the 1099's steps.
    def person
      @tax_setting = Current.organization.tax_setting
      earnings = Tax::YearEarnings.new(Current.organization, @tax_year, person_id: @row.person.id)
      @result = earnings.call[@row.person.id]
      @payments = earnings.payments
      @form = @row.form
      @year_closed = year_closed?
      @due_date = Tax::Calendar.nec_due_date(@tax_year)
      @threshold_cents = TaxForm1099.threshold_cents(@tax_year)
      @earlier_years = earlier_years(@row.person)
    end

    # ----- W-9s -----------------------------------------------------------

    # "Send a reminder now": everyone who needs a 1099 for the year, has no
    # W-9, and can be reached through CocoScout. The copy is the existing
    # request and reminder templates.
    def remind_w9s
      rows = Tax::YearRoster.new(Current.organization, @tax_year).needs.reject(&:w9?)
      sent, unreachable = [], []
      rows.each do |row|
        if row.requestable?
          send_w9_request(row)
          sent << row.display_name
        elsif !row.w9_excused?
          unreachable << row.display_name
        end
      rescue StaffW9Requester::Error => e
        Rails.logger.info("[Tax1099sController#remind_w9s] person #{row.person.id}: #{e.message}")
        unreachable << row.display_name
      end

      notice = sent.any? ? "Requested a W-9 from #{sent.to_sentence}." : "There was nobody to request a W-9 from."
      notice += " #{unreachable.to_sentence} #{unreachable.one? ? 'has' : 'have'} no CocoScout account to request it through." if unreachable.any?
      redirect_to manage_money_tax_1099s_path(tax_year: @tax_year), notice: notice
    end

    def request_w9
      return redirect_to(person_page_path, alert: "#{@row.display_name} already has a W-9 on file.") if @row.w9?
      return redirect_to(person_page_path, alert: "#{@row.display_name} has no CocoScout account to request a W-9 through.") unless @row.requestable?

      send_w9_request(@row)
      redirect_to person_page_path, notice: "Requested a W-9 from #{@row.display_name}, by email and notification."
    rescue StaffW9Requester::Error => e
      redirect_to person_page_path, alert: e.message
    end

    # The signed W-9: the PDF of one filled in online, or the file a manager
    # uploaded for a staff member. Either shows the full tax ID number, so
    # every open is logged, and an upload is streamed from here — never a
    # storage link someone could keep.
    def w9
      submission = @row.w9
      return redirect_to(person_page_path, alert: "#{@row.display_name} hasn't given you a W-9 yet.") unless submission

      TaxDocumentAccess.create!(organization: Current.organization, user: Current.user,
                                w9_submission: submission, ip_address: request.remote_ip)
      if submission.uploaded? && submission.document.attached?
        blob = submission.document.blob
        send_data blob.download, filename: blob.filename.to_s, type: blob.content_type, disposition: "inline"
      else
        pdf = Tax::W9Pdf.new(submission)
        send_data pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline"
      end
    end

    # ----- 1099s ----------------------------------------------------------

    # "Create the 1099s": a draft for everyone at or over the year's line
    # whose W-9 doesn't say corporation. Nobody else gets one.
    def create_forms
      return redirect_to(list_path, alert: not_closed_words) unless year_closed?

      forms = TaxForm1099.generate_for_year!(organization: Current.organization, tax_year: @tax_year, generated_by: Current.user)
      redirect_to list_path,
                  notice: forms.any? ? "Created or updated #{helpers.pluralize(forms.size, '1099')} for #{@tax_year}." : "Nobody needs a 1099 for #{@tax_year}: nobody was paid #{helpers.number_to_currency(TaxForm1099.threshold_cents(@tax_year) / 100, precision: 0)} or more."
    rescue ArgumentError => e
      redirect_to manage_staffing_settings_section_path(section: "taxes"), alert: e.message.upcase_first
    end

    # One person's 1099: created, or brought up to date with their payments
    # and W-9. "anyway" creates it below the line or for a corporation.
    def create_form
      return redirect_to(person_page_path, alert: not_closed_words) unless year_closed?

      forms = TaxForm1099.generate_for_year!(organization: Current.organization, tax_year: @tax_year, generated_by: Current.user,
                                             person_id: @row.person.id, anyway: params[:anyway] == "1")
      if forms.any?
        redirect_to person_page_path, notice: "#{@row.display_name}'s #{@tax_year} 1099 is up to date."
      else
        redirect_to person_page_path, alert: "#{@row.display_name} doesn't need a #{@tax_year} 1099. Choose \"Create a 1099 anyway\" to make one."
      end
    rescue ArgumentError => e
      redirect_to manage_staffing_settings_section_path(section: "taxes"), alert: e.message.upcase_first
    end

    # The PDF of a single 1099, the payer's copy (Copy C, full tax ID
    # number): it's for the payer's own records.
    def form
      pdf = Tax::Form1099NecPdf.new(@form, copy: :payer)
      send_data pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline"
    end

    # The recipient's copy (Copy B), to print and mail to someone who didn't
    # agree to get their 1099 electronically.
    def recipient_copy
      pdf = Tax::Form1099NecPdf.new(@form, copy: :recipient)
      send_data pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "inline"
    end

    def update
      return redirect_to(form_page_path, alert: "This 1099 has gone out. A change needs a correction, not an edit.") unless @form.editable?

      attrs = {
        adjustment_cents: dollar_field(params[:adjustment_dollars]),
        federal_withheld_cents: dollar_field(params[:federal_withheld_dollars]).abs,
        adjustment_note: params[:adjustment_note].to_s.strip.presence
      }
      attrs[:tip_occupation_codes] = Tax::TippedOccupations.clean(params[:tip_occupation_codes]) if params.key?(:tip_occupation_codes)
      # Anything changed on the 1099 itself is reviewed again.
      attrs[:status] = "draft" if @form.status == "ready" && attrs.except(:adjustment_note).any? { |name, value| @form.public_send(name) != value }
      if @form.update(attrs)
        redirect_to form_page_path, notice: "Updated #{@form.recipient_name}'s 1099."
      else
        redirect_to form_page_path, alert: @form.errors.full_messages.to_sentence
      end
    end

    # The manager has checked the amount and the W-9 details.
    def review
      return redirect_to(form_page_path, alert: "This 1099 has already gone out.") unless @form.editable?
      return redirect_to(form_page_path, alert: "#{@form.recipient_name}'s 1099 needs a W-9 on file before it can be reviewed.") unless @form.deliverable?

      return redirect_to(form_page_path, alert: "Choose what #{@form.recipient_name} was tipped for before reviewing this 1099.") if @form.needs_tip_occupation?

      @form.mark_ready!
      next_form = next_to_review(@form.tax_year)
      if next_form
        redirect_to manage_money_tax_1099s_person_path(next_form.person_id, tax_year: @form.tax_year),
                    notice: "#{@form.recipient_name}'s 1099 is reviewed. Next: #{next_form.recipient_name}."
      else
        redirect_to manage_money_tax_1099s_path(tax_year: @form.tax_year), notice: "#{@form.recipient_name}'s 1099 is reviewed. Every 1099 that can be reviewed has been."
      end
    end

    # Send the recipient's copy: an email and a notification pointing at
    # their copy on My Payments. Only for someone who agreed on their W-9 to
    # get it electronically; anyone else gets a printed copy in the mail.
    def deliver
      return redirect_to(form_page_path, alert: "This 1099 isn't reviewed yet.") unless @form.status == "ready"
      return redirect_to(form_page_path, alert: "This 1099 needs a W-9 on file before it can go out.") unless @form.deliverable?
      unless @form.electronic_delivery?
        return redirect_to(form_page_path, alert: "#{@form.recipient_name} didn't agree to get the 1099 electronically. Print the copy, mail it, and mark it as mailed.")
      end

      StaffTaxFormDeliverer.call(form: @form, sender: Current.user)
      @form.mark_delivered!
      redirect_to form_page_path, notice: "Sent #{@form.recipient_name}'s 1099."
    end

    # "Send the N that are ready": every reviewed 1099 for the year whose
    # recipient agreed to electronic delivery.
    def deliver_ready
      forms = Current.organization.tax_form_1099s.for_year(@tax_year).where(status: "ready").includes(:person).select(&:electronic_delivery?)
      forms.each do |form|
        StaffTaxFormDeliverer.call(form: form, sender: Current.user)
        form.mark_delivered!
      end
      redirect_to list_path, notice: forms.any? ? "Sent #{helpers.pluralize(forms.size, '1099')}." : "No reviewed 1099 was waiting to be sent."
    end

    # The printed copy went in the mail.
    def mark_mailed
      return redirect_to(form_page_path, alert: "This 1099 isn't reviewed yet.") unless @form.status == "ready"
      return redirect_to(form_page_path, alert: "This 1099 needs a W-9 on file before it can go out.") unless @form.deliverable?

      @form.mark_delivered!
      redirect_to form_page_path, notice: "Marked #{@form.recipient_name}'s 1099 as mailed."
    end

    # The manager confirms the 1099 was filed with the IRS. A reference and
    # notes are optional.
    def mark_filed
      return redirect_to(form_page_path, alert: "Only a 1099 that has gone out can be marked filed.") unless @form.status == "delivered"

      @form.mark_filed!(reference: params[:filing_reference], notes: params[:filing_notes])
      redirect_to form_page_path, notice: "Marked #{@form.recipient_name}'s 1099 as filed."
    end

    # Every 1099 for the year that has gone out, marked filed at once (one
    # file goes to the IRS for all of them).
    def mark_all_filed
      forms = Current.organization.tax_form_1099s.for_year(@tax_year).where(status: "delivered").to_a
      forms.each { |form| form.mark_filed!(reference: params[:filing_reference], notes: params[:filing_notes]) }
      redirect_to list_path, notice: forms.any? ? "Marked #{helpers.pluralize(forms.size, '1099')} as filed." : "No 1099 was waiting to be marked filed."
    end

    # Open a fresh correction that supersedes this one (see model). The old
    # form flips to "corrected".
    def correct
      original = @form
      unless original.status.in?(%w[delivered filed])
        return redirect_to(form_page_path, alert: "Only a 1099 that has gone out can be corrected.")
      end

      TaxForm1099.transaction do
        w9 = TaxForm1099.current_w9s(Current.organization, [ original.person_id ])[original.person_id]
        correction = original.dup
        correction.assign_attributes(status: "draft", delivered_at: nil, filed_at: nil,
                                     filing_reference: nil, filing_notes: nil, corrects: original,
                                     generated_by: Current.user)
        # Refresh the recipient snapshot only if they have a current W-9;
        # if they don't, keep the original's frozen snapshot rather than
        # clobbering it with "—" placeholders.
        TaxForm1099.snapshot_recipient_from(correction, w9: w9, name: original.recipient_name) if w9
        correction.save!
        original.update!(status: "corrected")
      end
      redirect_to form_page_path, notice: "Started a correction for #{original.recipient_name}. It goes out as a new, corrected 1099."
    end

    def void
      return redirect_to(form_page_path, alert: "A 1099 that has gone out can't be voided. Start a correction instead.") unless @form.editable?

      @form.void!
      redirect_to form_page_path, notice: "Voided that 1099 draft."
    end

    # One file with every reviewed, sent, and filed 1099 for the year, full
    # tax ID numbers included, to file from.
    def irs_file
      forms = Current.organization.tax_form_1099s.for_year(@tax_year).where(status: %w[ready delivered filed])
                     .includes(:w9_submission, organization: :tax_setting).to_a
      return redirect_to(list_path, alert: "No 1099 is reviewed yet, so there is nothing to put in the file.") if forms.empty?

      exporter = Tax::FilingExport.new(forms)
      send_data exporter.to_csv, filename: exporter.filename(@tax_year), type: "text/csv"
    end

    private

    def set_tax_year
      @tax_year = (params[:tax_year].presence || Tax::Calendar.working_tax_year).to_i
      @tax_year = Tax::Calendar.working_tax_year unless @tax_year.between?(2021, Date.current.year + 1)
    end

    def set_form
      @form = Current.organization.tax_form_1099s.find(params[:id])
      @tax_year = @form.tax_year
    end

    # Only someone the organization paid in the year, or who has a 1099 for
    # it: nobody else's page exists here.
    def set_person_row
      @roster = Tax::YearRoster.new(Current.organization, @tax_year)
      @row = @roster.row_for(params[:person_id])
      raise ActiveRecord::RecordNotFound if @row.nil?
    end

    def list_path
      manage_money_tax_1099s_path(tax_year: @tax_year)
    end

    def person_page_path
      manage_money_tax_1099s_person_path(@row.person.id, tax_year: @tax_year)
    end

    def form_page_path
      manage_money_tax_1099s_person_path(@form.person_id, tax_year: @form.tax_year)
    end

    # The year's payments are all in once the year is over.
    def year_closed?
      Date.current >= Date.new(@tax_year + 1, 1, 1)
    end

    def not_closed_words
      "#{@tax_year}'s 1099s can be created from January 1, #{@tax_year + 1}, once the year's last payments are in."
    end

    # Staff get the staff request or reminder; everyone else the performer one.
    def send_w9_request(row)
      if row.staff_member
        StaffW9Requester.call(staff_member: row.staff_member, sender: Current.user, reminder: row.staff_member.w9_requested_at.present?)
      else
        PerformerW9Requester.call(organization: Current.organization, person: row.person, paid_cents: row.total_cents,
                                  tax_year: @tax_year, reminder: row.w9_requested_at.present?)
      end
    end

    def next_to_review(tax_year)
      Current.organization.tax_form_1099s.for_year(tax_year).where(status: "draft").order(:recipient_name).detect(&:deliverable?)
    end

    # What the person was paid in the two years before, in a line each.
    def earlier_years(person)
      [ @tax_year - 1, @tax_year - 2 ].filter_map do |year|
        next if year < Current.organization.created_at.year

        paid = Tax::YearEarnings.new(Current.organization, year, person_id: person.id).call[person.id]&.net_cents.to_i
        form = Current.organization.tax_form_1099s.for_year(year).not_void.where(person_id: person.id).order(:id).last
        next if paid.zero? && form.nil?

        { year: year, paid_cents: paid, form: form }
      end
    end

    # A "$1,234.56" or "1234" string → cents (integer). Blank → 0. Negative
    # allowed for adjustments (the sign carries meaning).
    def dollar_field(value)
      return 0 if value.blank?

      (value.to_s.delete("$,").to_d * 100).round
    end

    # The years worth listing on the switcher: whichever have 1099s, plus
    # this year and the year being reported now. Newest first.
    def tax_year_options
      years = Current.organization.tax_form_1099s.distinct.pluck(:tax_year)
      years += [ Tax::Calendar.working_tax_year, Date.current.year, @tax_year ]
      years.uniq.sort.reverse
    end
  end
end
