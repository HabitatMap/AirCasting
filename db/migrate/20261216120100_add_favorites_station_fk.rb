# Locks: SHARE ROW EXCLUSIVE on `stations` (blocks writes, not reads). Only gov
# ingest writes it, so one 3s attempt is enough; a timeout rolls back cleanly.
# Deploy away from the gov imports (:16, :26, :28, :40, :56, :58 past the hour).
#
# Rollback: `down` takes ACCESS EXCLUSIVE on `stations`, up to lock_timeout.
class AddFavoritesStationFk < ActiveRecord::Migration[7.0]
  def up
    bound_locks
    add_foreign_key :favorites, :stations, on_delete: :cascade, if_not_exists: true
  end

  def down
    bound_locks
    remove_foreign_key :favorites, :stations, if_exists: true
  end

  private

  def bound_locks
    execute "SET LOCAL lock_timeout = '3s'"
    execute "SET LOCAL statement_timeout = '15s'"
  end
end
