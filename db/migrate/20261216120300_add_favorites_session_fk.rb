# Locks: SHARE ROW EXCLUSIVE on `sessions` (blocks writes, not reads). Every
# AirBeam upload writes `sessions` and queues behind the waiting ALTER; the v3
# ingesters give up after their own 1s lock_timeout and the AirBeam discards
# the reading. So the wait is bounded at 2s and retried.
# disable_ddl_transaction! makes the retry possible; SET LOCAL would be a no-op
# outside a transaction, so SET is reset in `ensure`.
#
# Deploy away from the jobs that write `sessions` in bulk: :01/:05 (averages),
# :16/:40 (EEA loader), :26/:56 (AirNow), :28/:58 (EPA).
# If all attempts fail, look in pg_stat_activity for an idle-in-transaction
# session or an anti-wraparound autovacuum on `sessions` before re-running.
#
# Rollback: `down` takes ACCESS EXCLUSIVE on `sessions`; reads wait too.
# Off-peak, in this order: sessions FK, users FK, stations FK, then the table.
class AddFavoritesSessionFk < ActiveRecord::Migration[7.0]
  disable_ddl_transaction!

  TABLE = :sessions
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
