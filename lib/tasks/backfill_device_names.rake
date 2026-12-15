# Gives every device the default name new devices get on insert — its streams'
# sensor_package_name (Device#sensor_package_name: `<Model>:<mac>`, 'Builtin' for
# the phone microphone) — unless its owner has set one through the rename
# endpoint.
#
# Two kinds of row need it:
# - names written by session creates before this release. FixedSessions::Creator
#   and MobileSessions::Creator copied `device.name` onto the shared row on every
#   create, and shipped Android 4.0.x and the iOS Mini V2 branch fill it with the
#   *session title* — not a label anyone chose for the device;
# - rows with no name at all (KMP never sends one).
#
# BEFORE is required: the deploy time of the release that stopped the creators
# writing `name`. From then on a new row is inserted with the default and only
# PATCH /api/v3/devices/:mac_address changes it, bumping `updated_at` — so
# `updated_at >= BEFORE` with a name means a label someone chose, and is kept.
# Run it after the deploy; running it before would let the next session create
# write a title back.
#
#   bundle exec rake devices:backfill_names BEFORE=2026-12-20T12:00:00Z DRY_RUN=1
#   bundle exec rake devices:backfill_names BEFORE=2026-12-20T12:00:00Z
#
# Idempotent: a rerun with the same BEFORE rewrites the same rows to the same
# value. `devices` is small (186 rows on 2026-12-15), so the rows are written one
# by one in Ruby, through Device#sensor_package_name itself, in one transaction
# under a lock_timeout — no SQL copy of the rule to keep in step.
namespace :devices do
  desc 'Set devices.name to its sensor_package_name where it is a session title or empty (BEFORE=<deploy time>)'
  task backfill_names: :environment do
    raw_before = ENV['BEFORE'].to_s
    before =
      begin
        Time.iso8601(raw_before)
      rescue ArgumentError
        nil
      end
    unless before
      abort(
        'BEFORE must be the ISO 8601 deploy time of the release that stopped ' \
        "session creates writing devices.name, e.g. 2026-12-20T12:00:00Z; got #{raw_before.inspect}",
      )
    end
    if before > Time.current
      abort("BEFORE is in the future (#{before.iso8601}); it must be the deploy time, which has passed")
    end

    # Interpolated into SET, which takes no bind parameters, so it is checked.
    lock_timeout = ENV.fetch('LOCK_TIMEOUT', '3s')
    unless lock_timeout.match?(/\A\d+\s*(us|ms|s|min|h|d)?\z/)
      abort("LOCK_TIMEOUT must be a Postgres interval such as '3s' or '500ms', got #{lock_timeout.inspect}")
    end

    dry_run = ENV['DRY_RUN'].present?

    scope = Device.where('name IS NULL OR updated_at < ?', before)
    kept = Device.where.not(name: nil).where('updated_at >= ?', before).count
    total = scope.count
    titles = scope.where.not(name: nil).count

    puts "#{total} device names to set to their sensor_package_name " \
         "(#{titles} written before #{before.iso8601}, #{total - titles} empty)"
    puts "#{kept} names updated since then are kept (set through the rename endpoint)"

    if total.zero?
      puts 'Nothing to backfill.'
      next
    end

    if dry_run
      puts 'DRY_RUN set — no rows written.'
      next
    end

    updated =
      ActiveRecord::Base.transaction do
        ActiveRecord::Base.connection.execute("SET LOCAL lock_timeout = '#{lock_timeout}'")
        # update_columns: `updated_at` stays as it was, so a rerun with the same
        # BEFORE selects the same rows, and the rename endpoint's timestamps keep
        # meaning "a user set this".
        devices = scope.to_a
        devices.each { |device| device.update_columns(name: device.sensor_package_name) }
        devices.size
      end

    puts "Set #{updated} device names."
  end
end
