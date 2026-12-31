# frozen_string_literal: true

# Superadmin, Do not email: the addresses no ordinary mail or newsletter
# goes to, because an email to them bounced for good or was marked as spam
# (EmailSuppression), and the one way to take an address off the list: a
# person who pressed "spam" by mistake, or an address that works again
# (Tim, 2026-12-31).
#
#   /superadmin/do-not-email
module Superadmin
  class EmailSuppressionsController < FinancesController
    def index
      @search = params[:q].to_s.strip.downcase
      scope = EmailSuppression.order(created_at: :desc)
      scope = scope.where("email LIKE ?", "%#{EmailSuppression.sanitize_sql_like(@search)}%") if @search.present?
      @total = scope.count
      @suppressions = scope.limit(200).to_a
      addresses = @suppressions.map(&:email)
      @names = Person.where(email: addresses).pluck(:email, :name).to_h { |email, name| [ email.to_s.downcase, name ] }
      @not_sent = EmailLog.where(delivery_status: "not_sent", recipient: addresses).group(:recipient).count
    end

    def destroy
      suppression = EmailSuppression.find(params[:id])
      cleared = suppression.lift!
      notice = "#{suppression.email} is off the list, and ordinary emails go there again."
      notice += " Mailgun's own record couldn't be cleared: remove the address from its bounces and complaints, or Mailgun will keep refusing it." if cleared == false
      redirect_to superadmin_do_not_email_path(q: params[:q].presence), notice: notice, status: :see_other
    end
  end
end
