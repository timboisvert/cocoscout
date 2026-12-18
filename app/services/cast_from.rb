# frozen_string_literal: true

# Who a production casts from: the one rule, for both sides of the app.
#
#   everyone in the production's own pool
#   + everyone in the pools it uses, if they're good for what it needs
#   - the people left out of the production
#
# Every page that needs to know who can be suggested, requested, or shown a
# production reads it from here, never from talent_pools directly. A pool that
# fills itself keeps its people in talent_pool_memberships like any other
# (TalentPoolFill), so the rule is one query.
module CastFrom
  LEFT_OUT = <<~SQL.squish
    NOT EXISTS (SELECT 1 FROM production_left_outs lo
                WHERE lo.production_id = %<production>s AND lo.person_id = m.member_id)
  SQL

  # (production_id, person_id), each pair once.
  PAIRS = <<~SQL.squish.freeze
    SELECT tp.production_id AS production_id, m.member_id::bigint AS person_id
      FROM talent_pool_memberships m
      JOIN talent_pools tp ON tp.id = m.talent_pool_id
     WHERE m.member_type = 'Person' AND tp.production_id IS NOT NULL AND #{format(LEFT_OUT, production: 'tp.production_id')}
    UNION
    SELECT s.production_id AS production_id, m.member_id::bigint AS person_id
      FROM talent_pool_memberships m
      JOIN talent_pool_shares s ON s.talent_pool_id = m.talent_pool_id
     WHERE m.member_type = 'Person' AND #{format(LEFT_OUT, production: 's.production_id')}
       AND NOT EXISTS (SELECT 1 FROM production_good_fors gf
                        WHERE gf.production_id = s.production_id
                          AND NOT EXISTS (SELECT 1 FROM person_casting_labels pl
                                           WHERE pl.casting_label_id = gf.casting_label_id AND pl.person_id = m.member_id))
  SQL

  module_function

  # [[production_id, person_id], ...]
  def pairs(production_ids: nil, person_ids: nil)
    connection = ApplicationRecord.connection
    where = []
    { production_id: production_ids, person_id: person_ids }.each do |column, ids|
      next if ids.nil?

      ids = Array(ids).map(&:to_i).uniq
      return [] if ids.empty?

      where << "cast_from.#{column} IN (#{ids.join(', ')})"
    end
    connection.select_rows("SELECT production_id, person_id FROM (#{PAIRS}) cast_from #{"WHERE #{where.join(' AND ')}" if where.any?}")
              .map { |row| row.map(&:to_i) }
  end

  def production_ids(person_ids) = pairs(person_ids: person_ids).map(&:first).uniq
  def person_ids(production_ids) = pairs(production_ids: production_ids).map(&:last).uniq

  def casts?(production, person_ids)
    pairs(production_ids: [ production.id ], person_ids: person_ids).any?
  end

  # The shows of the productions these people are cast from. With each: true,
  # a row per person, who is `source_person_id`.
  def shows(person_ids, each: false)
    scope = Show.joins(:production)
                .joins("INNER JOIN (#{PAIRS}) cast_from ON cast_from.production_id = shows.production_id")
                .where(cast_from: { person_id: person_ids })
    each ? scope.select("shows.*, cast_from.person_id AS source_person_id") : scope
  end
end
