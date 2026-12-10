# frozen_string_literal: true

require "rails_helper"

# Productions that share a talent pool are equals on the page: the pool can be
# reached and its sharing changed from any of them, and a new production can
# start using a pool that others already share (Tim, 2026-12-10: the list's
# card for three productions opened only the first, so the pool could not be
# shared with a fourth).
RSpec.describe "Manage::TalentPools sharing", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:kevin) { create(:production, organization: org, name: "Kevin") }
  let!(:mystery) { create(:production, organization: org, name: "Mystery Machine") }
  let!(:outside) { create(:production, organization: org, name: "Outside In") }
  let(:shared_pool) { mystery.talent_pool }

  before do
    # Mystery Machine's pool is the one Kevin uses too.
    TalentPoolShare.create!(talent_pool: shared_pool, production: kevin)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def tab_for(production)
    get manage_casting_settings_section_path(production_id: production, section: "talent_pool")
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  it "opens each production's own talent pool from the list, not only the first" do
    get manage_casting_talent_pools_path
    expect(response).to have_http_status(:ok)

    card = Nokogiri::HTML(response.body).at_css("[data-talent-pool-group='#{shared_pool.id}']")
    links = card.css("a").map { |a| a["href"] }
    expect(links).to include(manage_casting_talent_pool_path(kevin), manage_casting_talent_pool_path(mystery))
    expect(card.text).to include("These productions share one talent pool.")
  end

  it "lets any production in the shared pool change who shares it" do
    [ kevin, mystery ].each do |production|
      page = tab_for(production)
      box = page.at_css("[data-shared-pool]")
      expect(box.text).to include("Kevin and Mystery Machine share this talent pool.")
      expect(box.text).to include("Manage sharing")

      form = page.at_css("#share-talent-pool-modal form")
      expect(form["action"]).to eq(manage_casting_talent_pool_update_shares_path(mystery))
      expect(form.css("input[type=checkbox]").map { |box_input| box_input["value"] }).to include(outside.id.to_s)
    end

    patch manage_casting_talent_pool_update_shares_path(mystery),
          params: { shared_production_ids: [ kevin.id, outside.id ] }
    expect(outside.reload.effective_talent_pool).to eq(shared_pool)
    expect(kevin.reload.effective_talent_pool).to eq(shared_pool)
  end

  it "offers a production with its own pool the pool that others already share" do
    person = create(:person).tap { |p| org.people << p }
    outside.talent_pool.people << person

    page = tab_for(outside)
    offer = page.at_css("[data-joinable-pools]")
    expect(offer.text).to include("Kevin and Mystery Machine")
    expect(offer.text).to include("Use this pool")
    expect(offer.at_css("form")["action"]).to eq(manage_casting_talent_pool_join_shared_pool_path(outside))

    post manage_casting_talent_pool_join_shared_pool_path(outside),
         params: { talent_pool_id: shared_pool.id, bring_members: "1" }
    expect(response).to redirect_to(manage_casting_settings_section_path(production_id: outside, section: "talent_pool"))
    expect(flash[:notice]).to eq("Outside In now uses the talent pool shared by Kevin and Mystery Machine.")

    expect(outside.reload.effective_talent_pool).to eq(shared_pool)
    expect(shared_pool.people).to include(person)

    expect(tab_for(outside).at_css("[data-shared-pool]").text)
      .to include("Kevin, Mystery Machine, and Outside In share this talent pool.")
  end

  it "leaves the production's own people where they are unless they are brought along" do
    person = create(:person).tap { |p| org.people << p }
    outside.talent_pool.people << person

    post manage_casting_talent_pool_join_shared_pool_path(outside), params: { talent_pool_id: shared_pool.id }

    expect(outside.reload.effective_talent_pool).to eq(shared_pool)
    expect(shared_pool.people).not_to include(person)
  end

  it "never puts a production in two shared pools" do
    # Kevin already uses Mystery Machine's pool, and Mystery Machine's pool has
    # Kevin in it: neither can be pulled into Outside In's.
    patch manage_casting_talent_pool_update_shares_path(outside),
          params: { shared_production_ids: [ kevin.id, mystery.id ], confirmed: "1" }

    expect(TalentPoolShare.where(talent_pool: outside.talent_pool)).to be_empty
    expect(kevin.reload.effective_talent_pool).to eq(shared_pool)
    expect(mystery.reload.effective_talent_pool).to eq(shared_pool)

    # And a production already in a shared pool is offered no other.
    post manage_casting_talent_pool_join_shared_pool_path(kevin), params: { talent_pool_id: outside.talent_pool.id }
    expect(TalentPoolShare.where(production: kevin).count).to eq(1)
  end

  it "refuses a talent pool from another organization" do
    other_org = create(:organization, :pro)
    theirs = create(:production, organization: other_org, name: "Theirs")
    also_theirs = create(:production, organization: other_org, name: "Also Theirs")
    TalentPoolShare.create!(talent_pool: theirs.talent_pool, production: also_theirs)

    post manage_casting_talent_pool_join_shared_pool_path(outside), params: { talent_pool_id: theirs.talent_pool.id }

    expect(outside.reload.uses_shared_pool?).to be(false)
    expect(flash[:alert]).to eq("Outside In can't use that talent pool.")
  end
end
