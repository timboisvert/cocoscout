# frozen_string_literal: true

module Manage
  # Newsletters → Sign-up page (FollowerSignup; newsletters plan, step 8):
  # everything an organization needs to send people to a list's public
  # sign-up page. Its address, a QR code to print, the link for a profile,
  # and a form for the organization's own website. Every list has its own
  # page; the organization's is its main list's.
  class SignupPagesController < ManageController
    before_action :set_list

    def show
      @lists = Current.organization.mailing_lists.active.main_first.to_a
      @snippet = FollowerSignup.form_snippet(@url)
    end

    # The QR code on a sheet of its own, for a lobby or a table.
    def print
      render layout: "print"
    end

    private

    def set_list
      @list = Current.organization.mailing_lists.find_by(id: params[:list_id]) if params[:list_id].present?
      @list = MailingList.main_for!(Current.organization) unless @list && FollowerSignup.offered?(@list)
      @url = mailing_list_signup_url(code: @list.short_code!)
      @list_name = FollowerSignup.name_for(@list)
    end
  end
end
