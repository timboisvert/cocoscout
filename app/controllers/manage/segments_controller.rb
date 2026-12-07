# frozen_string_literal: true

module Manage
  # Segments, a place of their own under Newsletters: the list of them, a
  # segment's own page (who is in it, and how emails to it did), and the
  # builder, where the rule is a tree of conditions and groups kept in one
  # JSON field and the numbers beside it follow the rule as it changes
  # (count).
  class SegmentsController < ManageController
    PER_PAGE = 25
    SHOWN = %w[all yours starters].freeze

    before_action :set_segment, only: %i[show edit update destroy duplicate]

    def index
      SegmentStarters.ensure!(Current.organization)
      @shown = params[:show].to_s.presence_in(SHOWN) || "all"
      @query = params[:q].to_s.strip
      all = Current.organization.segments.to_a
      @totals = { "all" => all.size, "yours" => all.count { |segment| !segment.starter? }, "starters" => all.count(&:starter?) }
      @segments = all.select { |segment| @shown == "all" || (@shown == "starters") == segment.starter? }
      @segments = @segments.select { |segment| segment.name.downcase.include?(@query.downcase) } if @query.present?
      # An organization's own segments by name, then the starters in their order.
      @segments = @segments.sort_by { |segment| segment.starter? ? [ 1, SegmentStarters.place(segment), "" ] : [ 0, 0, segment.name.downcase ] }
      names = SegmentSentence::Names.new(Current.organization)
      @sentences = @segments.to_h { |segment| [ segment.id, segment.summary(names: names) ] }
      @counts = @segments.to_h { |segment| [ segment.id, segment.followers.count ] }
      @changes = SegmentRecord.changes(@segments)
      @last_written = last_written(@segments)
      @missing_starters = SegmentStarters.missing(Current.organization)
    end

    def new
      rule, name = SegmentPrefill.new(Current.organization, params).rule_and_name
      @segment = Current.organization.segments.new(name: name, rule: rule)
      load_builder
    end

    def edit
      load_builder
    end

    def create
      @segment = Current.organization.segments.new(name: params.dig(:segment, :name), rule: rule_from_params)
      save_and_answer("Saved. It keeps itself current.")
    end

    def update
      @segment.assign_attributes(name: params.dig(:segment, :name), rule: rule_from_params)
      save_and_answer("Saved.")
    end

    def show
      @sentence = @segment.sentence
      followers = @segment.followers
      @total = followers.count
      @emailable = followers.emailable.count
      @change = SegmentRecord.change(@segment)
      @emails = @segment.emails.limit(50).to_a
      @sales = FollowerEmailSales.for(Current.organization, @emails)
      @reports = @emails.to_h { |email| [ email.id, FollowerEmailReport.new(email) ] }
      load_people(followers)
    end

    def destroy
      @segment.destroy!
      redirect_to manage_segments_path, notice: "#{@segment.name} is removed. Nobody following you was removed, and emails already sent to it keep their reports."
    end

    def duplicate
      copy = @segment.duplicate!
      redirect_to manage_edit_segment_path(copy), notice: "This is a copy of #{@segment.name}. Change its name and its rules here."
    end

    # "Put the starters back": the ones that were removed, never one that
    # is still there.
    def starters
      made = SegmentStarters.restore!(Current.organization)
      names = made.map { |key| SegmentStarters::ALL.fetch(key).first }
      redirect_to manage_segments_path(show: "starters"),
                  notice: made.any? ? "#{names.to_sentence} #{made.one? ? 'is' : 'are'} back." : "All six starters are already here."
    end

    # The numbers beside the rule as it stands in the builder, and a few of
    # the people. A rule with a box left empty is answered with which ones,
    # never with a count of something else.
    def count
      rule = rule_from_params
      unfinished = SegmentRules.unfinished(Current.organization, rule)
      return render(json: { unfinished: unfinished }) if unfinished.any?

      inside = Current.organization.segments.where(id: params[:id]).pick(:id)
      return render(json: { loops: true }) if SegmentRules.loops?(Current.organization, inside, rule)

      counts = SegmentCounts.new(Current.organization, rule, inside: inside)
      limit = params[:people].to_i.clamp(4, 200)
      people = counts.query.followers.order(Arel.sql("followers.updated_at DESC, followers.id DESC")).limit(limit).to_a
      lines = SegmentPeople.new(people, zone: zone).lines
      render json: counts.to_h.merge(people: people.map { |follower| { name: follower.display_name, line: lines[follower.id] } })
    end

    # A production's dates, for a rule about one date: coming ones first.
    def dates
      production = Current.organization.productions.find_by(id: params[:production_id])
      return render(json: { dates: [] }) unless production

      shows = production.shows.where(canceled: false)
      coming = shows.where(date_and_time: Time.current..).order(:date_and_time).limit(150).to_a
      past = params[:coming].present? ? [] : shows.where(date_and_time: ...Time.current).order(date_and_time: :desc).limit(150).to_a
      render json: { dates: (coming + past).map { |show| { id: show.id, label: SegmentChoices.date_label(show, zone), coming: show.date_and_time >= Time.current } } }
    end

    private

    def zone = Current.organization.time_zone.presence || "Central Time (US & Canada)"

    def set_segment
      @segment = Current.organization.segments.find(params[:id])
    end

    # The builder keeps the whole rule in one JSON field. A form from
    # before the builder sent `match` and rows of `conditions`; that still
    # reads.
    def rule_from_params
      raw = params.dig(:segment, :rule).presence || params[:rule].presence
      return SegmentRules.clean(raw) if raw

      rows = params[:conditions]
      SegmentRules.clean("match" => params[:match], "conditions" => rows.respond_to?(:to_unsafe_h) ? rows.to_unsafe_h : rows)
    end

    def save_and_answer(notice)
      if @segment.save
        respond_to do |format|
          # "Save and write to them": the builder then posts the segment to
          # the route that makes a draft email.
          format.json { render json: { id: @segment.id, write_url: manage_follower_emails_path, segment_id: @segment.id } }
          format.html { redirect_to manage_segment_path(@segment), notice: notice }
        end
      else
        respond_to do |format|
          format.json { render json: { errors: @segment.errors.full_messages }, status: :unprocessable_content }
          format.html do
            load_builder
            flash.now[:alert] = @segment.errors.full_messages.to_sentence
            render (@segment.persisted? ? :edit : :new), status: :unprocessable_content
          end
        end
      end
    end

    def load_builder
      @choices = SegmentChoices.new(Current.organization, rule: @segment.tree, except_segment: @segment)
      @following = SegmentQuery.new(Current.organization, {}).following.count
    end

    # One page of the people in it, by name, with what the page says about
    # each; narrowed by the search box.
    def load_people(followers)
      @query = params[:q].to_s.strip
      if @query.present?
        like = "%#{Follower.sanitize_sql_like(@query.downcase)}%"
        # By name, or by address for the organization's own followers: an
        # address that is partly hidden on screen can't be searched for.
        followers = followers.where("LOWER(followers.name) LIKE :q OR (LOWER(followers.email) LIKE :q AND followers.id NOT IN (:hidden))",
                                    q: like, hidden: Follower.through_others_only.where(organization_id: Current.organization.id).select(:id))
      end
      @people_total = @query.present? ? followers.count : @total
      @page = [ params[:page].to_i, 1 ].max
      @pages = [ (@people_total / PER_PAGE.to_f).ceil, 1 ].max
      @page = @pages if @page > @pages
      @people = followers.includes(:follower_sources)
                         .order(Arel.sql("LOWER(COALESCE(NULLIF(followers.name, ''), followers.email)), followers.id"))
                         .offset((@page - 1) * PER_PAGE).limit(PER_PAGE).to_a
      about = SegmentPeople.new(@people, zone: zone)
      @last_came = about.last_came
      @shows = about.shows
      @since = SegmentRecord.since(@segment, @people.map(&:id))
    end

    # { segment id => when an email was last sent to it }
    def last_written(segments)
      ids = segments.map(&:id).to_set
      rows = Current.organization.follower_emails.sent_or_sending.where("jsonb_array_length(COALESCE(follower_emails.targets -> 'segment_ids', '[]'::jsonb)) > 0")
                    .pluck(:targets, :sent_at)
      rows.each_with_object({}) do |(targets, sent_at), latest|
        Array(targets["segment_ids"]).map(&:to_i).each do |id|
          latest[id] = sent_at if ids.include?(id) && sent_at && (latest[id].nil? || sent_at > latest[id])
        end
      end
    end
  end
end
