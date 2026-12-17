# Unique indexes lead on the target, not the user: a session or station delete
# cascades here by session_id / station_id.
#
# Rollback: drop the three FKs first (their own `down`s, in reverse order).
# Dropping this table while they exist takes ACCESS EXCLUSIVE on `sessions`,
# `users` and `stations` at once.
class CreateFavorites < ActiveRecord::Migration[7.0]
  def change
    create_table :favorites do |t|
      t.integer :user_id, null: false
      t.integer :session_id
      t.bigint :station_id
      t.integer :position, null: false
      t.datetime :created_at, null: false, default: -> { 'CURRENT_TIMESTAMP' }

      t.check_constraint 'num_nonnulls(session_id, station_id) = 1',
                         name: 'favorites_one_target_check'

      t.index %i[session_id user_id], unique: true,
              where: 'session_id IS NOT NULL',
              name: 'index_favorites_on_session_id_and_user_id'
      t.index %i[station_id user_id], unique: true,
              where: 'station_id IS NOT NULL',
              name: 'index_favorites_on_station_id_and_user_id'
      t.index %i[user_id position], name: 'index_favorites_on_user_id_and_position'
    end
  end
end
