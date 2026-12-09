# Threshold alerts on government stations. A station stream lives in
# `station_streams`, not `streams`, so an alert now points at exactly one of
# the two.
#
# Locks, on threshold_alerts (~122 rows in production): ACCESS EXCLUSIVE for
# milliseconds. Dropping NOT NULL and adding a nullable column are catalog
# changes; the CHECK, the FK validation and the index build each read 122 rows.
# The FK also takes SHARE ROW EXCLUSIVE on station_streams, which the gov ETL
# writes twice an hour — lock_timeout caps the wait if the ETL holds it. Deploy
# away from the imports (:16, :26, :40, :56 past the hour); a timeout rolls
# back cleanly and the migration can simply be re-run.
#
# ON DELETE CASCADE: gov rollouts delete and fold station streams. A blocking
# FK would fail those scripts; an alert on a stream that no longer exists has
# nothing to watch.
#
# No index on station_stream_id alone: a cascade delete scans 122 rows.
#
# Rollback, in this order, before `cap deploy:rollback` (the migration files
# must still be in the release):
#   1. db:migrate:down VERSION=20261208120100 — moves legacy gov alerts back.
#   2. Delete the remaining station alerts — users' alerts, operator's call:
#      `ThresholdAlert.on_station_streams.delete_all`
#   3. db:migrate:down VERSION=20261208120000 — this `down`. It restores NOT
#      NULL on stream_id (fails while any station alert exists) and drops the
#      FK, which takes ACCESS EXCLUSIVE on station_streams: map and station
#      reads wait, up to lock_timeout. Run it away from the gov imports
#      (:16, :26, :40, :56 past the hour).
class AddStationStreamToThresholdAlerts < ActiveRecord::Migration[7.0]
  INDEX = 'index_threshold_alerts_on_user_station_stream_direction'.freeze
  CHECK = 'threshold_alerts_one_target_check'.freeze

  def up
    execute "SET LOCAL lock_timeout = '3s'"

    change_column_null :threshold_alerts, :stream_id, true
    add_reference :threshold_alerts, :station_stream,
                  index: false, null: true,
                  foreign_key: { on_delete: :cascade }
    add_check_constraint :threshold_alerts,
                         'num_nonnulls(stream_id, station_stream_id) = 1',
                         name: CHECK
    add_index :threshold_alerts, %i[user_id station_stream_id direction],
              unique: true, name: INDEX,
              where: 'station_stream_id IS NOT NULL'
  end

  def down
    execute "SET LOCAL lock_timeout = '3s'"

    remove_index :threshold_alerts, name: INDEX
    remove_check_constraint :threshold_alerts, name: CHECK
    remove_reference :threshold_alerts, :station_stream, foreign_key: true
    change_column_null :threshold_alerts, :stream_id, false
  end
end
