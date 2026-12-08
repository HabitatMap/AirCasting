# One alert per user, stream *and direction*, so a stream can carry both an
# 'above' and a 'below' alert.
#
# Locks: one transaction, not CONCURRENTLY. threshold_alerts has ~122 rows in
# production, so the build holds SHARE and the drop ACCESS EXCLUSIVE for
# milliseconds, capped by lock_timeout. In return the swap is atomic: a failed
# run leaves the old index in place, never an INVALID new one that a re-run
# would skip before dropping the only valid index. It also never waits on
# long-running transactions elsewhere, as a CONCURRENTLY build does.
#
# The build cannot hit duplicates: (user_id, stream_id) is already unique.
#
# Rollback: `down` restores the (user_id, stream_id) unique index, which fails
# — atomically — while any stream has both directions for one user. Delete the
# 'below' rows first: `ThresholdAlert.below.delete_all`.
class SwapThresholdAlertsUniqueIndex < ActiveRecord::Migration[7.0]
  NEW_INDEX = 'index_threshold_alerts_on_user_stream_direction'.freeze
  OLD_INDEX = 'index_threshold_alerts_on_user_id_and_stream_id'.freeze

  def up
    execute "SET LOCAL lock_timeout = '3s'"

    add_index :threshold_alerts, %i[user_id stream_id direction], unique: true, name: NEW_INDEX
    remove_index :threshold_alerts, name: OLD_INDEX
  end

  def down
    execute "SET LOCAL lock_timeout = '3s'"

    add_index :threshold_alerts, %i[user_id stream_id], unique: true, name: OLD_INDEX
    remove_index :threshold_alerts, name: NEW_INDEX
  end
end
