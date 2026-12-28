# frozen_string_literal: true

module Manage
  # Year-end letters to donors (1.6, Nonprofits): who gets one for a year,
  # the letter itself, a test to yourself, sending them all, one donor's
  # again, and the ones with no email address as a PDF to print. A
  # nonprofit's only.
  class DonationLettersController < Manage::TicketingBaseController
    include NonprofitDonations

    PER_PAGE = 50

    before_action :require_change!, only: %i[deliver test text]
    before_action :set_year

    def index
      all = @donor_year.donors
      @pages = [ (all.size / PER_PAGE.to_f).ceil, 1 ].max
      @page = params[:page].to_i.clamp(1, @pages)
      @donors = all.slice((@page - 1) * PER_PAGE, PER_PAGE) || []
      @donor = @donor_year.find(params[:donor]) || @donor_year.donors.find(&:letter?)
      @status = Current.organization.nonprofit_status
    end

    # One donor's letter as a PDF.
    def show
      donor = @donor_year.find(params[:donor])
      return redirect_to(manage_donation_letters_path(year: @year), alert: "That donor gave nothing in #{@year}.") unless donor&.letter?

      send_data DonationLetterPdf.new(Current.organization, @year, donor).render,
                filename: "#{(donor.name || 'donor').parameterize}-#{@year}-donations.pdf", type: "application/pdf", disposition: "inline"
    end

    # The letters with no email address, one after another, to print.
    def print
      donors = @donor_year.to_print
      return redirect_to(manage_donation_letters_path(year: @year), alert: "Every donor in #{@year} has an email address, so there is nothing to print.") if donors.empty?

      send_data DonationLetterPdf.new(Current.organization, @year, donors).render,
                filename: "#{Current.organization.name.parameterize}-#{@year}-letters-to-print.pdf", type: "application/pdf", disposition: "inline"
    end

    # Every letter that has not gone yet; or one donor's, again if it has.
    def deliver
      if params[:donor].present?
        donor = @donor_year.find(params[:donor])
        return redirect_to(letters_path, alert: "That donor has no email address. Their letter is one of the ones to print.") unless donor&.emailed?

        DonationLettersJob.perform_later(Current.organization.id, @year, Current.user.id, [ donor.key ], again: true)
        redirect_to letters_path(donor: donor.key), notice: "#{donor.display_name}'s letter for #{@year} is on its way to #{donor.email}."
      else
        count = @donor_year.unsent.size
        return redirect_to(letters_path, alert: "Every letter for #{@year} has been sent. A donor's own menu sends theirs again.") if count.zero?

        DonationLettersJob.perform_later(Current.organization.id, @year, Current.user.id)
        redirect_to letters_path, notice: "#{helpers.pluralize(helpers.number_with_delimiter(count), 'letter')} for #{@year} #{count == 1 ? 'is' : 'are'} on #{count == 1 ? 'its' : 'their'} way."
      end
    end

    # The chosen donor's letter, to whoever is signed in.
    def test
      donor = @donor_year.find(params[:donor]) || @donor_year.donors.find(&:letter?)
      return redirect_to(letters_path, alert: "Nobody gave in #{@year}, so there is no letter to send.") unless donor

      DonationLetterMailer.letter(Current.organization, @year, donor.key, to: Current.user.email_address).deliver_later
      redirect_to letters_path(donor: donor.key), notice: "#{donor.display_name}'s letter is on its way to you at #{Current.user.email_address}. Nothing went to the donor."
    end

    # The letter's opening words: the organization's own, or back to ours.
    def text
      profile = Current.organization.nonprofit_profile || Current.organization.create_nonprofit_profile!
      profile.update!(letter_message: params[:letter_message].to_s.strip.first(600).presence)
      redirect_to letters_path(donor: params[:donor].presence), notice: (profile.letter_message ? "The letter's words were saved." : "The letter is back to the words every letter starts with.")
    end

    private

    def set_year
      years = DonorYear.years(Current.organization)
      @years = (years | [ DonorYear.current_year(Current.organization) ]).sort.reverse
      @year = params[:year].to_i.then { |year| @years.include?(year) ? year : DonorYear.current_year(Current.organization) }
      @donor_year = DonorYear.new(Current.organization, @year)
    end

    def letters_path(extra = {})
      manage_donation_letters_path({ year: @year }.merge(extra).compact)
    end
  end
end
