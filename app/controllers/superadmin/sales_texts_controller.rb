# frozen_string_literal: true

module Superadmin
  # Sales, Emails, Texts: every sales email, every starting text for a
  # reply, and the footer, changed here by whoever sells (Tim, 2026-12-16:
  # "when Andie feels like changing it, she can change it").
  class SalesTextsController < SalesController
    before_action :set_text, except: %i[index create]

    def index
      texts = ::Sales::Texts.all.index_by(&:key)
      @programs = SalesProgram.in_order.map { |program| [ program, (1..SalesProgram::STEPS).filter_map { |step| texts[program.text_key(step)] } ] }
      @replies = ::Sales::Texts.replies.to_a
      @footer = ::Sales::Texts.footer
    end

    def create
      text = ::Sales::Texts.add_reply!(name: params[:name], body: params[:body], by: Current.user)
      redirect_to superadmin_sales_texts_path, notice: "#{text.name} was added.", status: :see_other
    rescue ::Sales::Texts::Invalid => e
      redirect_to superadmin_sales_texts_path, alert: e.message, status: :see_other
    end

    def edit
      @subject = @text.subject
      @body = @text.body
      look
    end

    def update
      ::Sales::Texts.change!(@text, subject: params[:subject], body: params[:body], name: params[:name], by: Current.user)
      redirect_to edit_superadmin_sales_text_path(@text), notice: "Saved. Every email that hasn't gone out uses it.", status: :see_other
    rescue ::Sales::Texts::Invalid => e
      @subject = params[:subject].presence || @text.subject
      @body = params[:body].to_s
      look
      flash.now[:alert] = e.message
      render :edit, status: :unprocessable_content
    end

    # Only one someone added.
    def destroy
      return redirect_to(superadmin_sales_texts_path, alert: "That text stays. Change its words instead.", status: :see_other) unless ::Sales::Texts.own?(@text)

      @text.transaction do
        SalesTextVersion.where(content_template: @text).delete_all
        @text.destroy!
      end
      redirect_to superadmin_sales_texts_path, notice: "#{@text.name} was removed.", status: :see_other
    end

    # How it looks as it's written, for the page beside it.
    def preview
      @subject = params[:subject].presence || @text.subject
      @body = params[:body].to_s
      look
      render partial: "superadmin/sales_texts/preview", locals: { subject: @seen_subject, body: @seen_body, footer: @seen_footer }
    end

    def test
      raise ::Sales::Sender::NotReady, "Add a sales rep first." unless sales_rep

      @subject = params[:subject].presence || @text.subject
      @body = params[:body].to_s
      look
      ::Sales::Sender.new(sales_rep).test!(subject: @seen_subject, body: @seen_body, footer: @seen_footer)
      render json: { words: "A test is on its way to #{sales_rep.inbox_email}. Your changes aren't saved yet." }
    rescue ::Sales::Sender::NotReady => e
      render json: { words: e.message }, status: :unprocessable_content
    end

    def versions
      @versions = ::Sales::Texts.versions(@text).to_a
      @changed = ::Sales::Texts.changed(@text)
    end

    def bring_back
      version = SalesTextVersion.where(content_template: @text).find(params[:version_id])
      ::Sales::Texts.change!(@text, subject: version.subject, body: version.body, by: Current.user)
      redirect_to edit_superadmin_sales_text_path(@text), notice: "That version is back. The one it replaced is kept.", status: :see_other
    rescue ::Sales::Texts::Invalid => e
      redirect_to superadmin_sales_text_versions_path(@text), alert: e.message, status: :see_other
    end

    private

    def set_text
      @text = ::Sales::Texts.all.find(params[:id])
      @program = SalesProgram.all.find { |program| @text.key.start_with?("sales_#{program.key}_") }
      @step = @text.key[/_(\d)\z/, 1]&.to_i if @program
      @title = if @program then "Email #{@step}, #{SalesProgram.day_words(@step).downcase}"
      else ::Sales::Texts.footer?(@text) ? "Footer" : @text.name
      end
    end

    # The words with a made-up lead's details in them.
    def look
      sample = ::Sales::Composer.sample(sales_rep, program: @program)
      footer = ::Sales::Texts.footer?(@text)
      @seen_subject = sample.fill(@subject)
      @seen_subject = "Re: #{sample.fill(::Sales::Texts.for_step(@program, 1).subject)}" if @program && @step > 1
      name = @program ? sample.signature : sample.rep.first_name
      @seen_body = footer ? nil : ::Sales::Words.join(sample.fill(::Sales::Words.keep(@body)), name)
      @seen_footer = footer ? sample.fill(@body) : (sample.footer if @program)
    end
  end
end
