# frozen_string_literal: true

module Manage
  # Casting → Talent Pools: every pool in one list, each with its people.
  # Which pools a production casts from is its own page (CastFromController).
  class TalentPoolsController < Manage::ManageController
    include CrossOrgPersonLookup
    include TalentPoolAccess

    before_action :ensure_organization
    before_action :set_pool, except: %i[index create match]
    before_action :ensure_can_change_pool, except: %i[index show create match]

    def index
      load_pools
      @pool = (@for_any + @for_chosen).first
      load_people if @pool
      render :show
    end

    def show
      load_pools
      load_people
      @on_a_pool = true
    end

    def create
      pool = Current.organization.talent_pools.new(name: params[:name], fills_itself: params[:who] == "match", any_production: params[:productions] == "any")
      chosen = chosen_productions
      return no_pool_access unless may_create?(pool, chosen)

      labels = wanted_labels
      return back_with("Choose at least one thing they do, or one thing they are good for.") if pool.fills_itself? && labels.empty?
      return back_with("Choose at least one production.") if !pool.any_production? && chosen.empty?
      return back_with("Enter a name for the pool.") unless pool.valid?

      TalentPool.transaction do
        pool.save!
        pool.casting_labels = labels
        pool.keep_for!(chosen) unless pool.any_production?
        # Made from a production's own page: it casts from it.
        starting = params[:use_in].present? && Current.organization.productions.find_by(id: params[:use_in])
        pool.talent_pool_shares.find_or_create_by!(production: starting) if starting && pool.any_production?
      end
      TalentPoolFill.new(pool).call
      redirect_to(starting_path || manage_casting_pool_path(pool), notice: "#{pool.name} was created.")
    end

    def update
      return redirect_to(manage_casting_pool_path(@pool)) if @pool.own?

      any = params[:productions] == "any"
      chosen = chosen_productions
      return no_pool_access unless may_create?(@pool.dup.tap { |copy| copy.any_production = any }, chosen)
      return back_with("Choose at least one production.") if !any && chosen.empty?

      labels = wanted_labels
      return back_with("Choose at least one thing they do, or one thing they are good for.") if @pool.fills_itself? && labels.empty?

      @pool.assign_attributes(name: params[:name], any_production: any, starts_new_productions: any && params[:starts_new_productions] == "1")
      return back_with("Enter a name for the pool.") unless @pool.valid?

      TalentPool.transaction do
        @pool.save!
        @pool.casting_labels = labels if @pool.fills_itself?
        any ? @pool.talent_pool_productions.destroy_all : @pool.keep_for!(chosen)
      end
      TalentPoolFill.new(@pool).call
      redirect_to manage_casting_pool_path(@pool), notice: "#{@pool.name} was updated."
    end

    def destroy
      name = @pool.display_name
      anyone = @pool.talent_pool_memberships.exists?
      @pool.retire!
      redirect_to manage_casting_talent_pools_path, notice: "The #{name} talent pool was deleted.#{" The people who were in it are still in Contacts." if anyone}"
    end

    # How many people a new pool would hold, as its form is filled in.
    def match
      count = TalentPoolFill.matching(Current.organization, wanted_labels(write: false)).count
      render json: { count: count, words: "#{count} #{count == 1 ? 'person matches' : 'people match'} today" }
    end

    # A pick from the people picker: someone in Contacts, someone on CocoScout
    # outside the organization, or an email address to invite.
    def add_people
      return render(json: { error: "This pool fills itself." }, status: :unprocessable_content) if @pool.fills_itself?
      return invite if params[:invite].present?

      person = find_person_for_attach(params[:person_id])
      return head :not_found unless person

      attach(person)
      render json: { message: "#{person.name} was added." }
    end

    def remove_people
      people = chosen_people
      return back_with("Choose at least one person.") if people.empty?

      names = people.size > 3 ? "#{people.size} people" : people.map(&:name).to_sentence
      if params[:how] == "production" && (production = @pool.all_productions.find_by(id: params[:production_id]))
        people.each { |person| production.production_left_outs.find_or_create_by!(person: person) }
        redirect_to manage_casting_pool_path(@pool), notice: "#{names} #{people.one? ? 'is' : 'are'} left out of #{production.name}."
      else
        TalentPool.transaction { people.each { |person| @pool.remove!(person) } }
        redirect_to manage_casting_pool_path(@pool), notice: "#{names} #{people.one? ? 'was' : 'were'} removed from #{@pool.display_name}."
      end
    end

    # Someone taken out of a pool that fills itself, back in.
    def put_back
      person = @pool.left_out_people.find(params[:person_id])
      @pool.add!(person)
      redirect_to manage_casting_pool_path(@pool), notice: "#{person.name} is back in #{@pool.name}."
    end

    def copy_people
      to = visible_pools.where(fills_itself: false).find_by(id: params[:to_pool_id])
      return back_with("Choose a pool to add them to.") unless to
      return no_pool_access unless can_change_pool?(to)

      people = chosen_people
      people.each { |person| to.add!(person) }
      redirect_to manage_casting_pool_path(@pool), notice: "#{people.one? ? people.first.name : "#{people.size} people"} #{people.one? ? 'was' : 'were'} added to #{to.display_name}."
    end

    def take_back_invitation
      invitation = @pool.person_invitations.pending.find(params[:invitation_id])
      invitation.destroy!
      redirect_to manage_casting_pool_path(@pool), notice: "The invitation to #{invitation.email} was taken back."
    end

    private

    def ensure_organization
      redirect_to select_organization_path, alert: "Please select an organization first." unless Current.organization
    end

    def set_pool
      @pool = visible_pools.find_by(id: params[:id])
      redirect_to manage_casting_talent_pools_path, alert: "That talent pool isn’t here any more." unless @pool
    end

    def ensure_can_change_pool
      return if can_change_pool?(@pool)

      request.format.json? ? head(:forbidden) : no_pool_access
    end

    # Someone who runs one production makes pools for that one alone.
    def may_create?(pool, chosen)
      return true if can_change_shared_pools?

      !pool.any_production? && chosen.one? && managed_production_ids.include?(chosen.first.id)
    end

    def starting_path
      production = params[:use_in].present? && Current.organization.productions.find_by(id: params[:use_in])
      manage_casting_talent_pool_path(production) if production
    end

    def chosen_productions = Current.organization.productions.where(id: Array(params[:production_ids])).to_a

    def wanted_labels(write: true)
      [ [ CastingLabel::DOES, params[:does] ], [ CastingLabel::GOOD_FOR, params[:good_for] ] ].flat_map do |kind, names|
        if write
          CastingLabel.named(Current.organization, kind, names).to_a
        else
          # Before the starter list is written down, nobody has any of it.
          wanted = Array(names).map { |name| name.to_s.squish.downcase }
          found = Current.organization.casting_labels.where(kind: kind).where("lower(name) IN (?)", wanted).to_a
          found.size < wanted.uniq.size ? found + [ CastingLabel.new(kind: kind) ] : found
        end
      end
    end

    # Only people in the pool; a person in it may no longer be in Contacts.
    def chosen_people = @pool.people.where(id: Array(params[:person_ids])).order(:name).to_a

    def back_with(words)
      redirect_back_or_to(manage_casting_talent_pools_path, alert: words)
    end

    def attach(person)
      person.organizations << Current.organization unless person.organizations.exists?(Current.organization.id)
      @pool.add!(person)
    end

    def invite
      email = params[:email].to_s.strip.downcase
      name = params[:name].to_s.squish
      return render(json: { error: "Enter a name and an email address." }, status: :unprocessable_content) if email.blank? || name.blank?

      if (person = Person.find_by(email: email))
        attach(person)
        return render(json: { message: "#{person.name} was added." })
      end

      person = Person.create!(name: name, email: email, user: User.create_unclaimed!(email_address: email))
      person.organizations << Current.organization
      invitation = PersonInvitation.create!(email: email, organization: Current.organization, talent_pool: @pool)
      Manage::PersonMailer.person_invitation(invitation).deliver_later
      render json: { message: "#{name} was sent an invitation, and joins the pool when they accept it." }
    end

    # The list on the left. A production's own pool is listed once it has
    # people, by the production's name.
    def load_pools
      pools = visible_pools.includes(:production).to_a
      @counts = TalentPoolMembership.where(talent_pool_id: pools.map(&:id), member_type: "Person").group(:talent_pool_id).count
      across, own = pools.partition { |pool| !pool.own? }
      own.select! { |pool| @counts[pool.id].to_i.positive? && pool.production.type_in_house? && pool.production.archived_at.nil? }
      @for_any, chosen = across.partition(&:any_production?)
      @chosen_counts = TalentPoolProduction.where(talent_pool_id: chosen.map(&:id)).group(:talent_pool_id).count
      by_name = ->(list) { list.sort_by { |pool| pool.display_name.downcase } }
      @for_any = by_name.call(@for_any)
      @for_chosen = by_name.call(chosen + own)
    end

    def load_people
      @roster = TalentPoolRoster.new(@pool)
      @invitations = @pool.pending_invitations.order(:email).to_a
      @used_by = @pool.all_productions.order(:name).to_a
      @copy_to = (@for_any + @for_chosen).reject { |pool| pool == @pool || pool.fills_itself? || !can_change_pool?(pool) }
    end
  end
end
