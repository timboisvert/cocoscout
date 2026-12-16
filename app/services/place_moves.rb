# frozen_string_literal: true

# Moves what points at one place to another, writing down each thing it
# moved, so the same list can put it all back (VenueJoin). Works on the
# tables themselves: moving a show to its location's other copy is not a
# change to the show, and nobody is notified.
class PlaceMoves
  attr_reader :log

  def initialize(log = nil)
    @log = { "rows" => [], "json" => [], "fields" => [] }.merge(log || {})
  end

  # Points every row of the table at `to` in place of `from`. type: for a
  # two-part reference, [its type column, the type].
  def rows(table, column, from, to, type: nil)
    at = Arel::Table.new(table)
    condition = at[column].eq(from)
    condition = condition.and(at[type.first].eq(type.last)) if type
    ids = connection.select_values(at.project(at[:id]).where(condition)).map(&:to_i)
    return 0 if ids.empty?

    point(at, column, ids, to)
    @log["rows"] << [ table, column, from, to, ids ]
    ids.size
  end

  # Changes columns of one record, remembering what they were.
  def fields(record, values)
    changed = values.stringify_keys.reject { |name, value| record.read_attribute(name) == value }
    return if changed.empty?

    @log["fields"] << [ record.class.table_name, record.id, changed.keys.index_with { |name| record.read_attribute(name) } ]
    record.update_columns(changed.merge(record.has_attribute?(:updated_at) ? { "updated_at" => Time.current } : {}))
  end

  # A place's number inside saved data (a contract's draft), under any of
  # these names, in the shape it was saved in ("6" stays a word, 6 a number).
  def json(model, column, names, from, to)
    model.where("#{model.connection.quote_column_name(column)}::text LIKE ?", "%#{from.to_i}%").find_each do |record|
      data = record.read_attribute(column)
      paths = paths_to(data, names, from)
      next if paths.empty?

      paths.each { |path| set(data, path, same_shape(data.dig(*path), to)) }
      record.update_columns(column => data)
      paths.each { |path| @log["json"] << [ model.name, column, record.id, path, from, to ] }
    end
  end

  def put_back!
    @log["json"].reverse_each do |model, column, id, path, from, to|
      record = model.constantize.find_by(id: id) or next
      data = record.read_attribute(column)
      held = dig(data, path)
      next unless held.to_s == to.to_s

      set(data, path, same_shape(held, from))
      record.update_columns(column => data)
    end
    @log["rows"].reverse_each do |table, column, from, to, ids|
      at = Arel::Table.new(table)
      still = connection.select_values(at.project(at[:id]).where(at[:id].in(ids).and(at[column].eq(to)))).map(&:to_i)
      point(at, column, still, from) if still.any?
    end
    @log["fields"].reverse_each do |table, id, was|
      table.classify.constantize.unscoped.find_by(id: id)&.update_columns(was)
    end
  end

  private

  def connection = ActiveRecord::Base.connection

  def point(at, column, ids, to)
    change = Arel::UpdateManager.new.table(at).set([ [ at[column], to ] ]).where(at[:id].in(ids))
    connection.update(change)
  end

  def paths_to(data, names, from, path = [])
    case data
    when Hash
      data.flat_map do |key, value|
        next [ [ *path, key ] ] if names.include?(key.to_s) && value.to_s == from.to_s

        paths_to(value, names, from, [ *path, key ])
      end
    when Array then data.each_with_index.flat_map { |value, index| paths_to(value, names, from, [ *path, index ]) }
    else []
    end
  end

  def dig(data, path)
    data.dig(*path)
  rescue TypeError, NoMethodError
    nil
  end

  def set(data, path, value)
    (path.size > 1 ? data.dig(*path[0..-2]) : data)[path.last] = value
  end

  def same_shape(held, value) = held.is_a?(String) ? value.to_s : value
end
