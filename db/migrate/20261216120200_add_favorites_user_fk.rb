# Locks: SHARE ROW EXCLUSIVE on `users` (blocks writes, not reads). Devise
# `trackable` updates `users` on every authenticated API request, and those
# queue behind the waiting ALTER, so the wait is bounded at 2s and retried.
# disable_ddl_transaction! makes the retry possible; SET LOCAL would be a no-op
# outside a transaction, so SET is reset in `ensure`.
# If all attempts fail, look in pg_stat_activity for an idle-in-transaction
# session or an anti-wraparound autovacuum on `users` before re-running.
#
# Rollback: `down` takes ACCESS EXCLUSIVE on `users`; reads wait too. Off-peak.
class AddFavoritesUserFk < ActiveRecord::Migration[7.0]
  disable_ddl_transaction!

  TABLE = :users
  LOCK_TIMEOUT = '2s'.freeze
  STATEMENT_TIMEOUT = '15s'.freeze
  ATTEMPTS = 5
  BACKOFF = 5

  def up
    with_bounded_lock do
      add_foreign_key :favorites, TABLE, on_delete: :cascade, if_not_exists: true
    end
  end

  def down
    with_bounded_lock { remove_foreign_key :favorites, TABLE, if_exists: true }
  end

  private

  def with_bounded_lock
    execute "SET lock_timeout = '#{LOCK_TIMEOUT}'"
    execute "SET statement_timeout = '#{STATEMENT_TIMEOUT}'"

    attempt = 0
    begin
      yield
    rescue ActiveRecord::LockWaitTimeout
      attempt += 1
      raise if attempt >= ATTEMPTS

      say "lock on #{TABLE} not available after #{LOCK_TIMEOUT}, retry #{attempt}/#{ATTEMPTS - 1}"
      sleep BACKOFF
      retry
    ensure
      execute 'SET lock_timeout = DEFAULT'
      execute 'SET statement_timeout = DEFAULT'
    end
  end
end
