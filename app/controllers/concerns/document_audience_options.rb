# frozen_string_literal: true

# Builds the talent-pool / people options that feed a document's Sharing modal.
# Shared between Manage::DocumentsController (manager editing in-context) and
# My::DocumentsController (a manager viewing the doc from the talent side), so
# the Sharing modal behaves identically in both places.
module DocumentAudienceOptions
  extend ActiveSupport::Concern

  private

  # Returns [talent_pool_options, candidate_people] drawn from every production
  # the document applies to (falling back to fallback_production for a new doc).
  def document_audience_options(document, fallback_production)
    source_productions = (document&.persisted? ? document.productions.to_a : []).presence ||
                         [ fallback_production ].compact

    talent_pool_options = source_productions.flat_map { |p| talent_pool_options_for(p) }.uniq { |o| o[:id] }

    people = []
    source_productions.each { |p| people.concat(p.cast_people.to_a) if p.respond_to?(:cast_people) }
    talent_pool_options.each { |opt| people.concat(opt[:pool].members.select { |m| m.is_a?(Person) }) }
    candidate_people = people.uniq.sort_by { |p| p.name.to_s }

    [ talent_pool_options, candidate_people ]
  end

  # The pools worth offering for a production: the organization's that it
  # casts from, and its own once it has people.
  def talent_pool_options_for(production)
    pools = production.used_pools.in_use.order(:name).to_a
    pools << production.talent_pool if production.talent_pool.talent_pool_memberships.exists?
    pools.map do |pool|
      { id: pool.id, pool: pool, name: pool.own? ? "#{production.name} Talent Pool" : pool.name,
        subtitle: pool.own? ? "Talent pool" : "Talent pool, used by #{pluralize_productions(pool)}" }
    end
  end

  def pluralize_productions(pool)
    count = pool.talent_pool_shares.size
    "#{count} #{'production'.pluralize(count)}"
  end
end
