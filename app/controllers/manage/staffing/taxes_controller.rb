# frozen_string_literal: true

module Manage
  module Staffing
    # Staffing → Taxes. Every house staffer is an independent contractor, so the
    # org needs a signed W-9 from each one to send them a 1099. This page is the
    # to-do list for that: who's given one, who's been asked, who hasn't, and
    # "ask everyone who's missing" — used to roll this out to people who were
    # already on staff — which shows who gets it and the draft before sending.
    #
    # Only the W-9s (Tim, 2026-11-28): the 1099s are created, sent, and filed
    # in Money → Taxes (Manage::Tax1099sController), for everyone the
    # organization pays, since a person's staff pay and show pay go on one form.
    class TaxesController < Manage::ManageController
      # W-9s stay the owner's and managers': a Staffing role is hours and
      # schedules (OrganizationAccess).
      before_action :ensure_owner_or_manager_only
      before_action :set_staff_member, only: %i[request_w9 w9 upload_w9]

      def index
        @tax_setting = Current.organization.tax_setting
        members = Current.organization.organization_staff_members.active
                         .includes(:w9_submissions, organization: :tax_setting,
                                   person: [ :user, Manage::StaffingController::HEADSHOT_PRELOAD ])
                         .joins(:person).order("people.name").to_a
        # Missing W-9s come first.
        @members = members.sort_by.with_index { |member, index| [ member.needs_w9? ? 0 : 1, index ] }
        @by_status = @members.group_by(&:w9_status)
        @missing = @members.select(&:needs_w9?)
        @requestable_missing = @missing.select { |m| StaffW9Requester.requestable?(m) }
        @w9_draft = StaffW9Requester.bulk_draft(organization: Current.organization) if @requestable_missing.any?

        # The hand-off to Money → Taxes: how many people on staff need a 1099
        # for the year being worked toward, and how many of those W-9s are in.
        @tax_year = Tax::Calendar.working_tax_year
        staff_needing = Tax::YearRoster.new(Current.organization, @tax_year).needs.select(&:staff_member)
        @staff_needing_1099 = staff_needing.size
        @staff_needing_with_w9 = staff_needing.count(&:w9?)
        @nec_threshold_cents = TaxForm1099.threshold_cents(@tax_year)
      end

      # Ask a batch for their W-9, from the "Ask for W-9s" modal: the people
      # ticked there, each sent the manager's edited draft with their own first
      # name filled in. People who can't sign in yet are skipped and counted —
      # their onboarding invite covers it.
      def request_w9s
        ids = Array(params[:staff_member_ids]).map(&:to_i)
        return redirect_to(manage_staffing_taxes_path, alert: "Tick at least one person.") if ids.empty?

        targets = Current.organization.organization_staff_members.active
                         .includes(:w9_submissions, organization: :tax_setting, person: :user)
                         .where(id: ids).select(&:needs_w9?)

        sent = 0
        skipped = []
        targets.each do |member|
          if StaffW9Requester.requestable?(member)
            StaffW9Requester.call(staff_member: member, sender: Current.user,
                                  subject: params[:email_subject], body: params[:email_body])
            sent += 1
          else
            skipped << member.display_name
          end
        rescue StaffW9Requester::Error => e
          Rails.logger.info("[TaxesController#request_w9s] #{member.id}: #{e.message}")
          skipped << member.display_name
        end

        notice = sent.positive? ? "Requested a W-9 from #{helpers.pluralize(sent, 'person')}." : "Nobody new to request one from."
        if skipped.any?
          notice += " #{skipped.to_sentence} #{skipped.one? ? "hasn't" : "haven't"} set up an account yet — it will be requested during onboarding."
        end
        redirect_to manage_staffing_taxes_path, notice: notice
      end

      # One person, from their row or their staff page, with the manager's
      # edited copy from the invite-preview modal.
      def request_w9
        StaffW9Requester.call(staff_member: @staff_member, sender: Current.user,
                              subject: params[:email_subject], body: params[:email_body])
        redirect_to return_path, notice: "Requested a W-9 from #{@staff_member.display_name}. They have been emailed and messaged."
      rescue StaffW9Requester::Error => e
        redirect_to return_path, alert: e.message
      end

      # The signed W-9: the PDF of one filled in online, or the file a manager
      # uploaded. Either shows the full TIN, so every open is logged, and an
      # upload is streamed from here — never a storage link someone could keep.
      def w9
        submission = @staff_member.current_w9
        return redirect_to(return_path, alert: "#{@staff_member.display_name} hasn't given you a W-9 yet.") unless submission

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

      # Record a W-9 the org already has (paper, or another system): the file
      # plus what a 1099 needs, typed in. It becomes their current W-9.
      def upload_w9
        upload = StaffW9Upload.new(staff_member: @staff_member, uploaded_by: Current.user, params: params[:w9])
        if upload.save
          redirect_to return_path, notice: "Saved #{@staff_member.display_name}'s W-9."
        else
          redirect_to return_path, alert: "Couldn't save that W-9: #{upload.error_sentence}."
        end
      end

      private

      # Asked from the staff page (from=staff) → back to its Taxes tab;
      # otherwise back to the Taxes page.
      def return_path
        if params[:from] == "staff"
          manage_edit_staffing_staff_path(@staff_member, anchor: "taxes")
        else
          manage_staffing_taxes_path
        end
      end

      def set_staff_member
        @staff_member = Current.organization.organization_staff_members.find(params[:id])
      end
    end
  end
end
