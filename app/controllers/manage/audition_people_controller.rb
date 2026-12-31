# frozen_string_literal: true

module Manage
  # One person in an audition (1.5.3): their card in the People section's
  # right column, the one vote each reviewer casts, and Decide.
  class AuditionPeopleController < Manage::ManageController
    include AuditionPage
    include TalentPoolAccess

    before_action :set_person, except: %i[decide_several save_several]
    before_action :ensure_can_change_audition, except: %i[show vote]

    # The card, in the right column's frame; the whole People page when
    # opened on its own.
    def show
      return redirect_to(manage_audition_path(@audition, person: @person.id)) unless turbo_frame_request?

      render partial: "manage/audition_people/card_frame", locals: { row: @row, audition: @audition }
    end

    def vote
      return head(:forbidden) unless @audition.voting_enabled
      # A vote is changed until the person's decision is sent (Notify).
      if @row.decision&.notified?
        return back_to_person(notice: "#{@person.first_name.presence || @person.name}'s decision has been sent, so votes on them can't be changed.")
      end

      vote = AuditionRequestVote.find_or_initialize_by(audition_request: @row.request, user: Current.user)
      comment = params[:comment].to_s.strip.presence
      # The same vote pressed again, with the note as it was, takes it back.
      # Only a vote already cast can be pressed again: a new one starts out
      # as "yes" in the database, and a first Yes with no note is a vote.
      if params[:vote].blank? || (vote.persisted? && params[:vote] == vote.vote && comment == vote.comment.presence)
        vote.destroy if vote.persisted?
      else
        return head(:unprocessable_content) unless AuditionRequestVote.votes.key?(params[:vote].to_s)

        vote.vote = params[:vote]
        vote.comment = comment if params.key?(:comment)
        vote.save!
      end
      back_to_person
    end

    def decide
      render partial: "manage/audition_people/decide_frame", locals: { audition: @audition, people: [ @person ], rows: [ @row ] }
    end

    def save_decision
      result = decider(@person).save!(**decision_params)
      flash[:notice] = decision_words(result)
      back_to_person
    end

    def undo_decision
      decider(@person).undo!
      flash[:notice] = "#{@person.name} is undecided again. The pools and dates the decision added are taken away, and any they already had stay."
      back_to_person
    end

    # Taken off the list (their request stays, under Removed).
    def remove
      @row.request.archive!
      redirect_to manage_audition_path(@audition), notice: "#{@person.name} is off the list. You can bring them back from Removed.", status: :see_other
    end

    def restore
      @row.request.unarchive!
      back_to_person notice: "#{@person.name} is back on the list."
    end

    # Several people at once, chosen in the list.
    def decide_several
      people = chosen_people
      return redirect_to(manage_audition_path(@audition), alert: "Choose people in the list first.") if people.empty?

      rows = AuditionPeople.new(@audition).rows.select { |row| people.include?(row.person) }
      render partial: "manage/audition_people/decide_frame", locals: { audition: @audition, people: people, rows: rows }
    end

    def save_several
      people = chosen_people
      fields = decision_params
      people.each do |person|
        # Several at once add What they do and Good for; nobody loses one.
        labels = { does: (Array(fields[:does]) + CastingLabels.new(@audition.organization).names_by_person([ person.id ], CastingLabel::DOES)[person.id].to_a).uniq,
                   good_for: (Array(fields[:good_for]) + CastingLabels.new(@audition.organization).names_by_person([ person.id ], CastingLabel::GOOD_FOR)[person.id].to_a).uniq }
        decider(person).save!(**fields.merge(labels), adding: true)
      end
      redirect_to manage_audition_path(@audition), notice: "#{helpers.pluralize(people.size, 'decision')} saved. Nobody is notified until you press Notify.", status: :see_other
    end

    private

    def set_person
      @people = AuditionPeople.new(@audition, removed: params[:removed] == "1")
      @row = @people.row_for(params[:person_id]) || AuditionPeople.new(@audition, removed: true).row_for(params[:person_id])
      raise ActiveRecord::RecordNotFound unless @row

      @person = @row.person
    end

    def chosen_people
      ids = Array(params[:person_ids]).map(&:to_i)
      requests = @audition.audition_requests.active.where(requestable_type: "Person", requestable_id: ids)
      Person.where(id: requests.select(:requestable_id)).order(:name).to_a
    end

    # A name typed into What they do or Good for that is on neither list
    # joins the organization's list, for someone who may change the lists.
    def add_new_labels!
      return unless can_change_shared_pools?

      { CastingLabel::DOES => params[:does], CastingLabel::GOOD_FOR => params[:good_for] }.each do |kind, names|
        CastingLabel.start_list!(@audition.organization, kind)
        known = CastingLabel.choices(@audition.organization, kind).map(&:downcase)
        Array(names).compact_blank.map(&:squish).reject { |name| known.include?(name.downcase) }.uniq.each do |name|
          @audition.organization.casting_labels.create!(kind: kind, name: name)
        end
      end
    end

    # Decide changes only the pools and the productions' casts this person
    # may change anywhere else (TalentPoolAccess).
    def decider(person)
      AuditionDecide.new(@audition, person, by: Current.user,
                         may_pool: ->(pool) { can_change_pool?(pool) },
                         may_cast: ->(show) { can_change_shared_pools? || managed_production_ids.include?(show.production_id) })
    end

    def decision_params
      add_new_labels!
      casts = Array(params[:casts]).filter_map { |pair| pair.to_s.split(":").map(&:to_i).presence }
      {
        does: params.key?(:does) ? Array(params[:does]).compact_blank : nil,
        good_for: params.key?(:good_for) ? Array(params[:good_for]).compact_blank : nil,
        pool_ids: Array(params[:pool_ids]).compact_blank,
        casts: casts,
        not_this_time: params[:not_this_time] == "1"
      }
    end

    def decision_words(result)
      skipped = result.skipped.map { |show, role| role ? "#{role.name} on #{show.date_and_time.strftime('%B %-d')} is already full" : "#{show.date_and_time.strftime('%B %-d')} has no such part" }
      words = "Saved. #{@person.name} is notified only when you press Notify."
      skipped.any? ? "#{words} Not cast: #{skipped.to_sentence}." : words
    end

    def back_to_person(notice: nil)
      flash[:notice] = notice if notice
      redirect_to manage_audition_path(@audition, person: @person.id, stage: params[:stage].presence, removed: params[:removed].presence), status: :see_other
    end
  end
end
