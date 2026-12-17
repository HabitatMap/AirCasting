class FavoritesRepository
  ADD_ON_TOP = <<~SQL.freeze
    INSERT INTO favorites (user_id, session_id, station_id, position)
    SELECT :user_id, :session_id, :station_id, COALESCE(MAX(position), 0) + 1
    FROM favorites
    WHERE user_id = :user_id
    ON CONFLICT DO NOTHING
  SQL

  # No lock: two concurrent adds may share a position; Favorite.ordered breaks
  # the tie by id.
  def add_on_top(user:, target:)
    sql = ActiveRecord::Base.sanitize_sql_array(
      [ADD_ON_TOP, { user_id: user.id, session_id: nil, station_id: nil, **target }]
    )
    ActiveRecord::Base.connection.exec_insert(sql, 'FavoritesRepository#add_on_top')
  end

  # Writes 1..ids.size, never above the MAX a concurrent add reads, so that add
  # still lands on top.
  def rewrite_positions(user:, ids:)
    return if ids.empty?

    values = ids.each_with_index.map { |id, index| "(#{Integer(id)}, #{ids.size - index})" }

    ActiveRecord::Base.connection.execute(<<~SQL)
      UPDATE favorites
      SET position = v.position
      FROM (VALUES #{values.join(', ')}) AS v(id, position)
      WHERE favorites.id = v.id
        AND favorites.user_id = #{Integer(user.id)}
    SQL
  end

  def delete_by_uuid(user:, uuid:)
    ids =
      with_targets(user)
      .where('LOWER(sessions.uuid) = :uuid OR stations.uuid::text = :uuid', uuid: uuid.to_s.downcase)
      .select('favorites.id')

    Favorite.where(id: ids).delete_all
  end

  def uuids_by_id(user:)
    with_targets(user)
      .ordered
      .pluck('favorites.id', Arel.sql('COALESCE(LOWER(sessions.uuid), stations.uuid::text)'))
      .to_h
  end

  private

  # Session uuids are stored in mixed case; stations.uuid is compared as text so
  # a malformed uuid matches nothing instead of raising on the cast.
  def with_targets(user)
    user.favorites.left_joins(:session, :station)
  end
end
