# frozen_string_literal: true

# Turns the pools from before 1.5.2 into today's, once (the migration
# MovesTodaysTalentPools). Before, a production cast from exactly one pool:
# the organization's when it had a single one, else the pool it shared, else
# its own. Each production goes on casting from that same pool:
#
#   a pool only its own production used        stays that production's own
#   a pool several productions shared          the organization's, for exactly them
#   an organization's single pool              the organization's, for any production,
#                                              and new productions start with it
#   a list no production was casting from      set aside, people and all
#
# A course casts nobody: its lists, its students and instructors, become one,
# and stay its own.
class TalentPoolConversion
  Result = Struct.new(:kept, :shared, :single, :set_aside, keyword_init: true)

  def self.call = new.call

  def call
    @result = Result.new(kept: 0, shared: 0, single: 0, set_aside: 0)
    ActiveRecord::Base.transaction do
      sql("UPDATE talent_pools SET organization_id = productions.organization_id FROM productions WHERE productions.id = talent_pools.production_id AND talent_pools.organization_id IS NULL")
      Organization.unscoped.pluck(:id).each { |id| convert(id) }
    end
    @result
  end

  private

  def convert(organization_id)
    mode, single_id = rows("SELECT talent_pool_mode, organization_talent_pool_id FROM organizations WHERE id = #{organization_id}").first
    single_id = nil unless mode == "single"
    productions = rows("SELECT id, production_type FROM productions WHERE organization_id = #{organization_id} ORDER BY id")
    pools = rows("SELECT id, production_id FROM talent_pools WHERE organization_id = #{organization_id} ORDER BY id")
    shares = rows("SELECT s.production_id, s.talent_pool_id FROM talent_pool_shares s JOIN productions p ON p.id = s.production_id WHERE p.organization_id = #{organization_id} ORDER BY s.id")
    own = pools.group_by(&:last).transform_values { |list| list.map(&:first) }
    shared = shares.group_by(&:first).transform_values { |list| list.map(&:last) }

    users = Hash.new { |hash, key| hash[key] = [] }
    courses, others = productions.partition { |_, type| type == "course" }
    others.each do |id, type|
      # A contract's production only ever had the single pool when it was
      # given a share of it.
      pool = single_id if single_id && (type == "in_house" || shared[id]&.include?(single_id))
      pool ||= shared[id]&.first || own[id]&.first
      users[pool] << id if pool
    end
    courses.each { |id, _| join_lists(own[id] || []) }

    sql("DELETE FROM talent_pool_shares WHERE production_id IN (#{productions.map(&:first).join(', ')})") if productions.any?
    course_ids = courses.to_set(&:first)
    pools.each do |pool_id, owner_id|
      next if course_ids.include?(owner_id) && users[pool_id].empty?

      if pool_id == single_id then for_any(pool_id, users[pool_id])
      elsif users[pool_id] == [ owner_id ] then @result.kept += 1
      elsif users[pool_id].any? then for_chosen(pool_id, users[pool_id])
      elsif empty?(pool_id) && own[owner_id].first == pool_id then next # its own, with nobody in it yet
      else set_aside(pool_id, owner_id)
      end
    end
  end

  def for_any(pool_id, production_ids)
    @result.single += 1
    sql("UPDATE talent_pools SET production_id = NULL, any_production = TRUE, starts_new_productions = TRUE WHERE id = #{pool_id}")
    production_ids.each { |id| use(pool_id, id) }
  end

  def for_chosen(pool_id, production_ids)
    @result.shared += 1
    names = rows("SELECT name FROM productions WHERE id IN (#{production_ids.join(', ')}) ORDER BY lower(name)").flatten
    names = [ names.first, "#{names.size - 1} more" ] if names.size > 2
    sql("UPDATE talent_pools SET production_id = NULL, name = #{quote(names.to_sentence.truncate(80))} WHERE id = #{pool_id}")
    production_ids.each do |id|
      sql("INSERT INTO talent_pool_productions (talent_pool_id, production_id, created_at, updated_at) VALUES (#{pool_id}, #{id}, NOW(), NOW()) ON CONFLICT DO NOTHING")
      use(pool_id, id)
    end
  end

  def use(pool_id, production_id)
    sql("INSERT INTO talent_pool_shares (talent_pool_id, production_id, created_at, updated_at) VALUES (#{pool_id}, #{production_id}, NOW(), NOW()) ON CONFLICT DO NOTHING")
  end

  def set_aside(pool_id, owner_id)
    @result.set_aside += 1
    name = rows("SELECT name FROM productions WHERE id = #{owner_id}").first&.first
    sql("UPDATE talent_pools SET production_id = NULL, set_aside_at = NOW(), name = #{quote(name.to_s.truncate(80))} WHERE id = #{pool_id}")
  end

  # A course's lists become its first one.
  def join_lists(pool_ids)
    first, *rest = pool_ids
    rest.each do |id|
      sql("INSERT INTO talent_pool_memberships (talent_pool_id, member_type, member_id, created_at, updated_at) SELECT #{first}, member_type, member_id, created_at, updated_at FROM talent_pool_memberships WHERE talent_pool_id = #{id} ON CONFLICT DO NOTHING")
      sql("UPDATE talent_pools SET production_id = NULL, set_aside_at = NOW() WHERE id = #{id}")
    end
  end

  def empty?(pool_id)
    rows("SELECT 1 FROM talent_pool_memberships WHERE talent_pool_id = #{pool_id} LIMIT 1").empty? &&
      rows("SELECT 1 FROM person_invitations WHERE talent_pool_id = #{pool_id} LIMIT 1").empty?
  end

  def connection = ActiveRecord::Base.connection
  def sql(statement) = connection.execute(statement)
  def rows(statement) = connection.select_rows(statement)
  def quote(value) = connection.quote(value)
end
