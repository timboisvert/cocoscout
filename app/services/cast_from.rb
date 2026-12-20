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

  OWN = <<~SQL.squish.freeze
    SELECT tp.production_id AS production_id, m.member_id::bigint AS person_id
      FROM talent_pool_memberships m
      JOIN talent_pools tp ON tp.id = m.talent_pool_id
     WHERE m.member_type = 'Person' AND tp.production_id IS NOT NULL AND #{format(LEFT_OUT, production: 'tp.production_id')}
  SQL

  # %<kept>s narrows to pools kept for chosen productions.
  SHARED = <<~SQL.squish.freeze
    SELECT s.production_id AS production_id, m.member_id::bigint AS person_id
      FROM talent_pool_memberships m
      JOIN talent_pool_shares s ON s.talent_pool_id = m.talent_pool_id
      JOIN talent_pools shared ON shared.id = s.talent_pool_id
     WHERE m.member_type = 'Person' AND #{format(LEFT_OUT, production: 's.production_id')} %<kept>s
       AND NOT EXISTS (SELECT 1 FROM production_good_fors gf
                        WHERE gf.production_id = s.production_id
                          AND NOT EXISTS (SELECT 1 FROM person_casting_labels pl
                                           WHERE pl.casting_label_id = gf.casting_label_id AND pl.person_id = m.member_id))
  SQL

  # (production_id, person_id), each pair once.
  PAIRS = "#{OWN} UNION #{format(SHARED, kept: '')}".freeze

  # Who a production asks about its dates without a request (Tim,
  # 2026-12-19): its own pool, and the pools kept for it among chosen
  # productions. Someone it reaches only through a pool any production may
  # use is asked only when a request names them (REQUESTED). Ronnie's
  # worry: a performer in a pool five productions use would otherwise have
  # every date of all five to answer.
  ASKED_PAIRS = "#{OWN} UNION #{format(SHARED, kept: 'AND shared.any_production = false')}".freeze

  # (show_id, person_id) for every date a request named someone for.
  REQUESTED = <<~SQL.squish.freeze
    SELECT DISTINCT (d.value)::bigint AS show_id, (p.value)::bigint AS person_id
      FROM availability_requests r
      CROSS JOIN LATERAL jsonb_array_elements_text(r.show_ids) d
      CROSS JOIN LATERAL jsonb_array_elements_text(r.person_ids) p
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

  # Who of these productions' people are asked about its dates without a
  # request (ASKED_PAIRS).
  def asked_person_ids(production_ids)
    ids = Array(production_ids).map(&:to_i).uniq
    return [] if ids.empty?

    sql = ApplicationRecord.sanitize_sql_array([ "SELECT DISTINCT person_id FROM (#{ASKED_PAIRS}) asked WHERE asked.production_id IN (?)", ids ])
    ApplicationRecord.connection.select_values(sql).map(&:to_i)
  end

  # The dates these people are asked about, for My Tasks and My
  # availability: every date of a production that asks them without a
  # request, and the dates a request named them for. A row per person, who
  # is `source_person_id`.
  def asked_shows(person_ids)
    ids = Array(person_ids).map(&:to_i).uniq
    return Show.none if ids.empty?

    asked = ApplicationRecord.sanitize_sql_array([ <<~SQL.squish, { ids: ids } ])
      SELECT sh.id AS show_id, a.person_id FROM shows sh
        JOIN (#{ASKED_PAIRS}) a ON a.production_id = sh.production_id
       WHERE a.person_id IN (:ids)
      UNION
      SELECT r.show_id, r.person_id FROM (#{REQUESTED}) r WHERE r.person_id IN (:ids)
    SQL
    Show.joins(:production).joins("INNER JOIN (#{asked}) asked ON asked.show_id = shows.id")
        .select("shows.*, asked.person_id AS source_person_id")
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
