# frozen_string_literal: true

module Superadmin
  # Sales, Leads, Add a sheet: the file, its columns, and what each row
  # would become. Nothing is a lead until the last button.
  class SalesSheetsController < SalesController
    before_action :set_import, except: %i[new create]

    def new
      @before = LeadImport.where(status: %w[columns review added]).order(id: :desc).limit(20)
    end

    def create
      file = params[:file]
      return redirect_to(new_superadmin_sales_sheet_path, alert: "Choose a file first.", status: :see_other) unless file.respond_to?(:original_filename)

      headers, rows = ::Sales::SheetReader.read(file.original_filename, file.read)
      import = LeadImport.create!(filename: file.original_filename, headers: headers, rows: rows, created_by: Current.user)
      redirect_to superadmin_sales_sheet_path(import), status: :see_other
    rescue ::Sales::SheetReader::Unreadable => e
      redirect_to new_superadmin_sales_sheet_path, alert: e.message, status: :see_other
    end

    def show
      return redirect_to(superadmin_sales_leads_path, notice: "#{@import.filename} was already added.") unless @import.status.in?(%w[columns review])

      @step = @import.status == "review" && params[:step] != "columns" ? :review : :columns
      @review = ::Sales::ImportReview.new(@import) if @step == :review
    end

    def update
      columns = LeadImport::FIELDS.keys.index_with { |field| params.dig(:columns, field).presence_in(@import.headers) }.compact
      return redirect_to(superadmin_sales_sheet_path(@import, step: "columns"), alert: "Choose the column with the organization's name.", status: :see_other) if columns["name"].blank?

      @import.update!(columns: columns, source: params[:source].to_s.squish.presence, status: "review", answers: {})
      redirect_to superadmin_sales_sheet_path(@import), status: :see_other
    end

    def answer
      answer = params[:answer].presence_in(%w[use blank two same])
      rows = params[:row] == "all" ? ::Sales::ImportReview.new(@import).questions.select { |row| row.question.to_s == params[:question] }.map(&:index) : [ params[:row].to_i ]
      @import.update!(answers: @import.answers.merge(rows.to_h { |row| [ row.to_s, answer ] })) if answer
      redirect_to superadmin_sales_sheet_path(@import), status: :see_other
    end

    def add
      ::Sales::ImportReview.new(@import).add!(by: Current.user)
      redirect_to superadmin_sales_leads_path(stage: "new"), notice: "#{helpers.pluralize(@import.added_count, 'lead')} added. Nobody has been written to.", status: :see_other
    rescue ActiveRecord::RecordNotSaved => e
      redirect_to superadmin_sales_leads_path, alert: e.message, status: :see_other
    end

    # One still being looked at is thrown away; one that was added is taken
    # back, until one of its leads has been worked.
    def destroy
      if @import.added?
        return redirect_to(new_superadmin_sales_sheet_path, alert: "Some of its leads have been worked, so it stays.", status: :see_other) unless @import.can_undo?

        @import.undo!
      else
        @import.destroy!
      end
      redirect_to new_superadmin_sales_sheet_path, notice: "#{@import.filename} was removed.", status: :see_other
    end

    private

    def set_import = @import = LeadImport.find(params[:id])
  end
end
