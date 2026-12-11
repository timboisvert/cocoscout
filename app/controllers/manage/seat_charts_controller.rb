# frozen_string_literal: true

module Manage
  # Seat charts (advanced ticketing plan §1): drawn for one room from
  # Ticketing → Settings → Rooms and seating. A chart is built from sections
  # (rows of seats, tables, a standing area) dragged into place, with labels
  # (stage, bar, entrance) that sell nothing; each seat can be marked a
  # wheelchair space, a companion seat or restricted view, or not for sale.
  # Active charts are the ones productions and dates pick from.
  #
  # The chart's page is a workspace run by seat_chart_editor_controller.js:
  # every change it makes is sent here as JSON and answered with the whole
  # chart (Ticketing::ChartPayload), which it redraws from. The same
  # actions still take a plain form and redirect.
  class SeatChartsController < Manage::TicketingBaseController
    before_action :set_chart, except: %i[new create]
    before_action :set_for_production
    # This page lays a section out again from a few numbers; a chart drawn
    # in the designer in ways it can't (turned, curved, moved by hand) is
    # changed only there.
    before_action :leave_to_the_designer, only: %i[add_section update_section remove_section add_rows add_label update_label remove_label]

    def new
      @room = org_rooms.find(params[:room_id])
      @chart = SeatChart.new(location_space: @room, name: "#{@room.known_as} seating")
    end

    def create
      @room = org_rooms.find(params.dig(:seat_chart, :location_space_id))
      @chart = Current.organization.seat_charts.new(location_space: @room, name: params.dig(:seat_chart, :name).to_s.squish.presence || "#{@room.known_as} seating")
      if @chart.save
        redirect_to chart_path, notice: "#{@chart.name} is started. Add its rows, tables and standing areas."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def show
      return redirect_to(manage_design_seat_chart_path(@chart)) if @chart.designer_only?

      @payload = Ticketing::ChartPayload.for(@chart)
    end

    # The designer: the chart, full screen, kept in the browser as one
    # document (Ticketing::ChartDocument) and saved whole by save_document.
    def design
      @document = Ticketing::ChartDocument.for(@chart)
      render layout: "designer"
    end

    def save_document
      body = JSON.parse(request.raw_post)
      Ticketing::ChartDocument.apply!(@chart, body.is_a?(Hash) ? body["document"] : nil)
      render json: { document: Ticketing::ChartDocument.for(@chart) }
    rescue Ticketing::ChartDocument::Stale => e
      render json: { error: e.message, stale: true }, status: :conflict
    rescue Ticketing::ChartDocument::Invalid, JSON::ParserError => e
      words = e.is_a?(Ticketing::ChartDocument::Invalid) ? e.message : "The chart did not arrive whole. Reload the page and try again."
      render json: { error: words, document: Ticketing::ChartDocument.for(@chart.reload) }, status: :unprocessable_content
    end

    def update
      attrs = params.require(:seat_chart).permit(:name)
      if @chart.update(name: attrs[:name].to_s.squish)
        answer(notice: "Saved.")
      else
        answer(alert: @chart.errors.full_messages.to_sentence)
      end
    end

    # Draft → active (productions can pick it), active → archived (they
    # can't any more; dates already on it keep selling), archived → active.
    def change_status
      to = params[:status].to_s
      return redirect_to(chart_path, alert: "That can't be done.") unless to.in?(SeatChart::STATUSES)
      return redirect_to(chart_path, alert: "Add at least one seat or standing area first.") if to == "active" && @chart.seat_count.zero? && @chart.standing_capacity.zero?

      @chart.update!(status: to)
      redirect_to chart_path, notice: { "active" => "#{@chart.name} is active. A room or a production can sell on it now.", "archived" => "#{@chart.name} is archived.", "draft" => "Back to a draft." }[to]
    end

    def destroy
      return redirect_to(manage_seat_chart_path(@chart), alert: "This chart is in use; archive it instead.") if @chart.in_use?

      room = @chart.location_space
      RoomTicketingSetting.where(default_seat_chart_id: @chart.id).update_all(default_seat_chart_id: nil)
      @chart.destroy!
      redirect_to manage_ticketing_settings_path(section: "rooms"), notice: "#{@chart.name} is gone; #{room.known_as} has no chart."
    end

    # A section of rows ("Orchestra: 12 rows of 20 from A"), tables ("6
    # tables of 4") or a standing area. It lands under everything already
    # in the room, to be dragged from there. The workspace sends only the
    # kind; the numbers start at a usual size and are changed on its right.
    def add_section
      p = params.require(:seat_section).permit(:name, :kind, :rows, :per_row, :first_row, :first_number, :standing_capacity, :best_order, :table_shape, :tables_per_row)
      kind = p[:kind].to_s.in?(SeatSection::KINDS) ? p[:kind].to_s : "rows"
      section = @chart.sections.new(name: p[:name].to_s.squish.presence || @chart.free_section_name(default_section_name(kind)), kind: kind,
                                    standing_capacity: kind == "standing" ? (p[:standing_capacity].presence || 30).to_i : 0,
                                    best_order: p[:best_order].presence || "center", table_shape: p[:table_shape].presence || "round",
                                    tables_per_row: (p[:tables_per_row].presence || 3).to_i,
                                    # New tables go to one party, priced per seat, two people or more.
                                    table_sale: kind == "tables" ? "party" : "seats", party_minimum: (2 if kind == "tables"),
                                    position: (@chart.sections.maximum(:position) || 0) + 1)
      return answer(alert: section.errors.full_messages.to_sentence) unless section.save

      if section.standing?
        section.layout!
      else
        tables = section.tables?
        section.add_rows!(count: p[:rows].presence || (tables ? 6 : 5), per_row: p[:per_row].presence || (tables ? 4 : 10),
                          first_row: p[:first_row].presence || (tables ? "T1" : "A"), first_number: p[:first_number].presence || 1)
      end
      answer(notice: "Added #{section.name}: #{section.standing? ? "standing room for #{section.standing_capacity}" : helpers.pluralize(section.live_seat_count, 'seat')}.", section_id: section.id)
    end

    # A section's name and numbers, and where it sits. Only what is sent
    # changes: the workspace sends the one field that was changed, or x and
    # y when the section is dropped somewhere new.
    def update_section
      section = @chart.sections.find(params[:section_id])
      p = params.require(:seat_section).permit(:name, :standing_capacity, :best_order, :table_shape, :tables_per_row, :rows, :per_row, :first_row, :first_number, :x, :y,
                                               :table_sale, :party_minimum, :reopen_empty_seats, :table_sides)
      SeatSection.transaction do
        section.name = p[:name].to_s.squish if p.key?(:name)
        section.best_order = p[:best_order] if p.key?(:best_order)
        section.table_shape = p[:table_shape] if p.key?(:table_shape)
        # The sides of each table that have seats, sent as "top bottom".
        section.seat_sides = p[:table_sides].to_s.split if section.tables? && p.key?(:table_sides)
        section.tables_per_row = p[:tables_per_row].to_i if p.key?(:tables_per_row)
        if section.tables?
          section.table_sale = p[:table_sale] if p.key?(:table_sale)
          section.party_minimum = p[:party_minimum].presence&.to_i&.clamp(1, [ section.per_row, 1 ].max) if p.key?(:party_minimum)
          section.reopen_empty_seats = p[:reopen_empty_seats] == "1" if p.key?(:reopen_empty_seats)
        end
        section.standing_capacity = p[:standing_capacity].to_i if section.standing? && p.key?(:standing_capacity)
        section.save!
        if section.seated?
          section.renumber!(first_row: p[:first_row], first_number: p[:first_number]) if p.key?(:first_row) || p.key?(:first_number)
          if p.key?(:rows) || p.key?(:per_row)
            section.resize!(count: p[:rows].presence || section.row_count, per_row: p[:per_row].presence || section.per_row)
          elsif p.key?(:best_order) || p.key?(:table_shape) || p.key?(:tables_per_row) || p.key?(:table_sides)
            section.layout!
          end
        end
        section.move_to!(p[:x], p[:y]) if p.key?(:x) && p.key?(:y)
      end
      answer(notice: "Saved #{section.name}.")
    rescue ActiveRecord::RecordInvalid => e
      answer(alert: e.record.errors.full_messages.to_sentence)
    rescue SeatSection::Locked => e
      answer(alert: e.message)
    end

    # More rows on a section that has some.
    def add_rows
      section = @chart.sections.find(params[:section_id])
      return answer(alert: "A standing area has no rows.") if section.standing?

      p = params.permit(:rows, :per_row, :first_row, :first_number)
      made = section.add_rows!(count: p[:rows], per_row: p[:per_row], first_row: p[:first_row].presence || section.rows.last&.first.to_s.succ.presence || "A", first_number: p[:first_number].presence || 1)
      answer(notice: "Added #{helpers.pluralize(made.size, 'seat')} to #{section.name}.")
    end

    def remove_section
      section = @chart.sections.find(params[:section_id])
      return answer(alert: "#{section.name} has tickets on its seats. Mark its seats not for sale instead of removing it.") if section.on_tickets?

      section.destroy!
      @chart.reorder!(@chart.sections.reload.map(&:id))
      answer(notice: "Removed #{section.name}.")
    end

    # The sections in the order Best available offers them, top first.
    def reorder
      @chart.reorder!(Array(params[:ids]))
      answer(notice: "Saved.")
    end

    # The stage, the bar, an entrance: they sell nothing.
    def add_label
      label = @chart.add_label!(params[:kind], text: params[:text])
      answer(notice: "Added a label.", label_id: label.id)
    end

    def update_label
      label = @chart.labels.find(params[:label_id])
      label.text = params[:text] if params.key?(:text)
      label.x = params[:x].to_i.clamp(0, 3_000) if params.key?(:x)
      label.y = params[:y].to_i.clamp(0, 6_000) if params.key?(:y)
      label.save ? answer(notice: "Saved.") : answer(alert: label.errors.full_messages.to_sentence)
    end

    def remove_label
      @chart.labels.find(params[:label_id]).destroy!
      answer(notice: "Removed the label.")
    end

    # Mark the picked seats: a kind, for sale or not, a note. seat_ids[] +
    # what to do.
    def update_seats
      seats = Seat.where(id: Array(params[:seat_ids]).map(&:to_i), seat_section_id: @chart.sections.select(:id))
      return answer(alert: "Pick some seats first.") if seats.empty?

      change = {}
      change[:kind] = params[:kind] if params[:kind].to_s.in?(Seat::KINDS)
      change[:killed] = params[:killed].to_s.in?(%w[1 true]) if params.key?(:killed)
      change[:note] = params[:note].to_s.strip.first(120).presence if params.key?(:note)
      seats.update_all(change.merge(updated_at: Time.current)) if change.any?
      what = change[:kind] ? Seat::KIND_LABELS[change[:kind]].downcase : (change.key?(:killed) ? (change[:killed] ? "not for sale" : "back on sale") : "noted")
      answer(notice: "#{helpers.pluralize(seats.size, 'seat')} #{what}.")
    end

    private

    def set_chart
      @chart = Current.organization.seat_charts.includes(:location_space).find(params[:id])
    end

    # The production the chart was opened from, carried along so the
    # chart's page can lead back to its seating.
    def set_for_production
      @for_production = params[:production_id].present? ? Current.organization.productions.find_by(id: params[:production_id]) : nil
    end

    def leave_to_the_designer
      answer(alert: "This chart is changed in the designer now. Reload the page to open it there.") if @chart.designer_only?
    end

    def chart_path = manage_seat_chart_path(@chart, production_id: @for_production&.id)

    def org_rooms
      LocationSpace.joins(:location).where(locations: { organization_id: Current.organization.id })
    end

    def default_section_name(kind)
      { "tables" => "Tables", "standing" => "Standing room" }.fetch(kind.to_s, "Seats")
    end

    # A form gets a redirect back to the chart; the workspace gets the
    # whole chart again (and the words of what went wrong, if anything did).
    def answer(notice: nil, alert: nil, **extra)
      respond_to do |format|
        format.html { redirect_to manage_seat_chart_path(@chart), **{ notice: notice, alert: alert }.compact }
        format.json { render json: { chart: Ticketing::ChartPayload.for(@chart.reload), error: alert, **extra }.compact, status: alert ? :unprocessable_content : :ok }
      end
    end
  end
end
