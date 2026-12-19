# frozen_string_literal: true

require "rails_helper"

# Casting → Talent Pools, and a production's Who you cast from (1.5.2).
RSpec.describe "Talent pools", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:circus) { create(:production, organization: org, name: "Bright Star Circus") }
  let!(:cabaret) { create(:production, organization: org, name: "Cabaret") }
  let(:ana) { create(:person, name: "Ana").tap { |p| org.people << p } }
  let(:ben) { create(:person, name: "Ben").tap { |p| org.people << p } }

  def sign_in(user) = post(handle_signin_path, params: { email_address: user.email_address, password: password })
  def pool_named(name) = org.talent_pools.find_by!(name: name)
  def page = Nokogiri::HTML(response.body)

  describe "as the owner" do
    before { sign_in(owner) }

    it "creates a pool for chosen productions, which cast from it at once" do
      post manage_casting_talent_pools_path, params: { name: "Saturday company", who: "hand", productions: "chosen", production_ids: [ circus.id, cabaret.id ] }

      pool = pool_named("Saturday company")
      expect(response).to redirect_to(manage_casting_pool_path(pool))
      expect(pool.chosen_productions).to contain_exactly(circus, cabaret)
      expect(circus.used_pools).to include(pool)
    end

    # Tim, 2026-12-19: renaming pool 131 on cocoscout.com gave an error. Saving
    # a pool kept for chosen productions put back the productions it already
    # had, and the model's own "already taken" check stopped it.
    it "renames a pool kept for chosen productions, keeping the ones it had and adding one" do
      post manage_casting_talent_pools_path, params: { name: "Saturday company", who: "hand", productions: "chosen", production_ids: [ circus.id, cabaret.id ] }
      pool = pool_named("Saturday company")
      variety = create(:production, organization: org, name: "Variety Hour")
      pool.add!(ana)

      patch manage_casting_pool_path(pool), params: { name: "Saturday 2PM Company", productions: "chosen", production_ids: [ circus.id, cabaret.id, variety.id ] }
      expect(response).to redirect_to(manage_casting_pool_path(pool))
      expect(pool.reload.name).to eq("Saturday 2PM Company")
      expect(pool.chosen_productions).to contain_exactly(circus, cabaret, variety)
      expect(pool.shared_productions).to contain_exactly(circus, cabaret, variety)

      # Adding someone already in it, or choosing a pool a production already casts from, is no error either.
      expect { pool.add!(ana) }.not_to change { pool.talent_pool_memberships.count }
      expect { circus.talent_pool_shares.find_or_create_by!(talent_pool: pool) }.not_to change(TalentPoolShare, :count)
    end

    it "creates a pool that fills itself, with everyone who matches already in it" do
      CastingLabels.new(org).set!(ana, does: [ "Stand-up" ], good_for: [ "Family shows" ])
      get manage_casting_pool_match_path, params: { does: [ "Stand-up" ], good_for: [ "Family shows" ] }
      expect(response.parsed_body).to eq("count" => 1, "words" => "1 person matches today")

      post manage_casting_talent_pools_path, params: { name: "Family-friendly comedians", who: "match", productions: "any", does: [ "Stand-up" ], good_for: [ "Family shows" ] }

      pool = pool_named("Family-friendly comedians")
      expect(pool.people).to contain_exactly(ana)
      expect(circus.used_pools).to be_empty # any production may use it; none does until it's chosen

      get manage_casting_pool_path(pool)
      expect(page.text).to include("Ana")
      expect(page.at_css("[data-people-picker='pool-picker']")).to be_nil
    end

    it "asks for what a pool needs" do
      post manage_casting_talent_pools_path, params: { name: "Nobody's", who: "hand", productions: "chosen" }
      expect(flash[:alert]).to eq("Choose at least one production.")
      post manage_casting_talent_pools_path, params: { name: "Everything", who: "match", productions: "any" }
      expect(flash[:alert]).to eq("Choose at least one thing they do, or one thing they are good for.")
      expect(org.talent_pools.where(name: [ "Nobody's", "Everything" ])).to be_empty
    end

    it "removes someone from the pool, or only leaves them out of one production" do
      pool = create(:talent_pool, production: nil, organization: org, name: "Company")
      pool.keep_for!([ circus, cabaret ])
      [ ana, ben ].each { |person| pool.add!(person) }

      post manage_casting_pool_remove_path(pool), params: { person_ids: [ ana.id ], how: "production", production_id: circus.id }
      expect(flash[:notice]).to eq("Ana is left out of Bright Star Circus.")
      expect(pool.people.reload).to contain_exactly(ana, ben)
      expect(circus.casts_from?([ ana.id ])).to be(false)
      expect(cabaret.casts_from?([ ana.id ])).to be(true)

      post manage_casting_pool_remove_path(pool), params: { person_ids: [ ana.id, ben.id ], how: "pool" }
      expect(pool.people.reload).to be_empty
    end

    it "copies people to another pool" do
      company = create(:talent_pool, :for_any, organization: org, name: "Company")
      circus.talent_pool.add!(ana)

      post manage_casting_pool_copy_path(circus.talent_pool), params: { person_ids: [ ana.id ], to_pool_id: company.id }

      expect(company.people).to contain_exactly(ana)
      expect(circus.talent_pool.people).to contain_exactly(ana)
    end

    it "deletes a pool and keeps its people in Contacts" do
      pool = create(:talent_pool, :for_any, organization: org, name: "Company")
      create(:talent_pool_share, talent_pool: pool, production: circus)
      pool.add!(ana)

      delete manage_casting_pool_path(pool)

      expect(circus.casts_from?([ ana.id ])).to be(false)
      expect(org.people).to include(ana)
      get manage_casting_talent_pools_path
      expect(page.css("nav[aria-label='Talent pools']").text).not_to include("Company")
    end

    it "deletes a production's own pool the same way, says the people stay, and lets it start again" do
      [ ana, ben ].each { |person| circus.talent_pool.add!(person) }
      get manage_casting_pool_path(circus.talent_pool)
      expect(page.at_css("#delete-pool").text.squish).to include("This deletes the pool, not the 2 people in it.", "They stay in Contacts")

      delete manage_casting_pool_path(circus.talent_pool)

      expect(circus.reload.cast_from_people).to be_empty
      expect(org.people).to include(ana, ben)
      get manage_casting_talent_pools_path
      expect(page.css("nav[aria-label='Talent pools']").text).not_to include("Bright Star Circus")

      post manage_casting_pool_people_path(circus.talent_pool), params: { person_id: ana.id }
      expect(circus.reload.cast_from_people).to contain_exactly(ana)
    end

    it "starts and stops a production casting from a pool, and sets what they have to be good for" do
      pool = create(:talent_pool, :for_any, organization: org, name: "Comedians")
      [ ana, ben ].each { |person| pool.add!(person) }
      CastingLabels.new(org).set!(ana, good_for: [ "Family shows" ])

      patch manage_casting_talent_pool_use_path(circus), params: { pool_id: pool.id, use: "1" }
      patch manage_casting_talent_pool_good_for_path(circus), params: { good_for: [ "Family shows" ] }
      follow_redirect!
      expect(page.text.squish).to include("1 of the 2 people in these pools is good for it.")
      expect(circus.reload.cast_from_people).to contain_exactly(ana)

      patch manage_casting_talent_pool_use_path(circus), params: { pool_id: pool.id, use: "0" }
      expect(circus.reload.cast_from_people).to be_empty
    end

    it "refuses a pool kept for other productions, and another organization's" do
      others = create(:talent_pool, production: nil, organization: org, name: "Cabaret only")
      others.keep_for!([ cabaret ])
      theirs = create(:talent_pool, :for_any, organization: create(:organization))

      [ others, theirs ].each do |pool|
        patch manage_casting_talent_pool_use_path(circus), params: { pool_id: pool.id, use: "1" }
        expect(response).to have_http_status(:not_found)
      end
      expect(circus.used_pools).to be_empty
      get manage_casting_pool_path(theirs)
      expect(response).to redirect_to(manage_casting_talent_pools_path)
    end

    it "sets one person's lists, several people's at once, and the lists themselves" do
      patch manage_casting_labels_person_path(ana), params: { does: [ "Host" ], good_for: [ "Family shows" ] }
      post manage_casting_labels_people_path, params: { person_ids: [ ana.id, ben.id ], does: [ "Magic" ] }
      labels = CastingLabels.new(org)
      expect(labels.names_by_person([ ana.id, ben.id ], "does")).to eq(ana.id => %w[Host Magic], ben.id => [ "Magic" ])

      get manage_casting_labels_person_path(ana)
      expect(page.css("input[name='does[]'][checked]").map { |box| box["value"] }).to contain_exactly("Host", "Magic")

      patch manage_casting_labels_path, params: { new_names: { does: [ "Juggling" ] } }
      expect(org.casting_labels.does.pluck(:name)).to include("Juggling")

      host = org.casting_labels.does.find_by!(name: "Host")
      patch manage_casting_labels_path(format: :json), params: { names: { host.id => "Emcee" } }
      expect(response.parsed_body.dig("does", "renamed")).to eq("Host" => "Emcee")
      expect(response.parsed_body.dig("does", "names")).to include("Emcee", "Juggling")
      patch manage_casting_labels_path(format: :json), params: { names: { host.id => "Magic" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to eq("Magic is already on the list.")
      host.reload.update!(name: "Host")

      get manage_person_path(ana)
      expect(page.at_css("[data-casting-labels]").text.squish).to include("What they do HostMagic", "Good for Family shows", "Only your team sees this.")

      outsider = create(:person)
      get manage_casting_labels_person_path(outsider)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "as one production's team manager" do
    let(:manager) { create(:user, password: password) }
    let!(:shared) { create(:talent_pool, :for_any, organization: org, name: "Comedians") }
    let!(:kept) { create(:talent_pool, production: nil, organization: org, name: "Cabaret only").tap { |pool| pool.keep_for!([ cabaret ]) } }

    before do
      create(:person, user: manager).tap { |p| manager.update!(default_person: p) }
      OrganizationRole.create!(user: manager, organization: org, company_role: "member")
      ProductionPermission.create!(user: manager, production: circus, role: "manager")
      sign_in(manager)
    end

    it "changes its own pool, and only sees one any production can use" do
      post manage_casting_pool_people_path(circus.talent_pool), params: { person_id: ana.id }
      expect(circus.talent_pool.people).to contain_exactly(ana)

      get manage_casting_pool_path(shared)
      expect(response).to have_http_status(:ok)
      expect(page.text).not_to include("Delete this pool")

      post manage_casting_pool_people_path(shared), params: { person_id: ana.id }
      expect(shared.people).to be_empty
      delete manage_casting_pool_path(shared)
      expect(shared.reload.set_aside_at).to be_nil
    end

    it "doesn't see another production's pool" do
      get manage_casting_pool_path(kept)
      expect(response).to redirect_to(manage_casting_talent_pools_path)
      get manage_casting_talent_pools_path
      expect(response.body).not_to include("Cabaret only")
    end

    it "creates pools for its own production, never for another or for any" do
      post manage_casting_talent_pools_path, params: { name: "Mine", who: "hand", productions: "chosen", production_ids: [ circus.id ] }
      post manage_casting_talent_pools_path, params: { name: "Theirs", who: "hand", productions: "chosen", production_ids: [ circus.id, cabaret.id ] }
      post manage_casting_talent_pools_path, params: { name: "Any", who: "hand", productions: "any" }

      expect(org.talent_pools.where(name: %w[Mine Theirs Any]).pluck(:name)).to eq([ "Mine" ])
    end

    it "sets what people do, and leaves the lists themselves to the owner and managers" do
      patch manage_casting_labels_person_path(ana), params: { does: [ "Host" ] }
      expect(CastingLabels.new(org).names_by_person([ ana.id ], "does")[ana.id]).to eq([ "Host" ])

      patch manage_casting_labels_path, params: { new_names: { does: [ "Juggling" ] } }
      expect(org.casting_labels.pluck(:name)).not_to include("Juggling")
    end
  end
end
