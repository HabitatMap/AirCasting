# Threshold alerts gain a direction: notify when a reading goes above the value
# (every existing row) or below it (new, /api/v3 only).
#
# Locks: ACCESS EXCLUSIVE on threshold_alerts (~122 rows in production) for
# milliseconds. The default is a constant, so Postgres records it in the catalog
# without rewriting the table; the CHECK scans 122 rows.
#
# Deploy: same deploy as the code. Until the unique index is swapped in the next
# migration, nothing can create a second row per (user, stream) — and only the
# new v3 endpoint writes 'below'.
#
# Rollback: `down` drops the constraint and the column. Run it only after the
# index swap has been rolled back, which itself refuses while any 'below' row
# exists.
class AddDirectionToThresholdAlerts < ActiveRecord::Migration[7.0]
  def up
    # LOCAL: scoped to this migration's transaction, so it cannot linger on
    # the connection into the next migration.
    execute "SET LOCAL lock_timeout = '3s'"

    add_column :threshold_alerts, :direction, :string, null: false, default: 'above'
    add_check_constraint :threshold_alerts,
                         "direction IN ('above', 'below')",
                         name: 'threshold_alerts_direction_check'
  end

  def down
    execute "SET LOCAL lock_timeout = '3s'"

    remove_check_constraint :threshold_alerts, name: 'threshold_alerts_direction_check'
    remove_column :threshold_alerts, :direction
  end
end
