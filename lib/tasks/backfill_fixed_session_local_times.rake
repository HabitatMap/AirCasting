# Repairs start_time_local / end_time_local on fixed sessions created by
# POST /api/v3/fixed_sessions before FixedSessions::Creator converted the
# creation instant into the session's zone. It stored the UTC wall clock as if
# it were local, and ingest can only move start earlier and end later, so:
#
#   - west of UTC (US, Mexico, Canada): end stuck up to |offset| hours in the
#     future, until the data passes it — never, for a short session;
#   - east of UTC (Europe, Africa, Asia): start |offset| hours too early, forever;
#   - no measurements at all: both wrong.
#
# Measurement times were never affected. Production sizing, 2026-12-09: 315
# candidates, 149 wrong (.agents/investigations/fixed-session-local-times-2026-12).
#
#   bundle exec rake fixed_sessions:backfill_local_times DRY_RUN=1
#   bundle exec rake fixed_sessions:backfill_local_times SESSION_IDS=1979819
#   bundle exec rake fixed_sessions:backfill_local_times
#
# Run after the creator fix is deployed, or new sessions keep arriving wrong.
#
# The target is what the fixed creator plus ingest would have produced: the
# creation instant in the session's zone, widened to the first and last
# measurement. Only sessions off by more than TOLERANCE are written — the
# pre-#1237 ingest set the times straight from minute-aligned measurements, which
# leaves harmless sub-minute differences that are not worth rewriting.
#
# Idempotent: a repaired session is within tolerance, so a rerun skips it. A
# session busy with an upload past LOCK_TIMEOUT is skipped and reported; rerun.
namespace :fixed_sessions do
  desc 'Repair start/end_time_local on v3-created fixed sessions (UTC stored as local)'
  task backfill_local_times: :environment do
    dry_run = ENV['DRY_RUN'].present?
    pause = Float(ENV.fetch('SLEEP', 0.05))
    tolerance = 60.seconds

    # Interpolated into SET, which takes no bind parameters.
    lock_timeout = ENV.fetch('LOCK_TIMEOUT', '3s')
    unless lock_timeout.match?(/\A\d+\s*(us|ms|s|min|h|d)?\z/)
      abort("LOCK_TIMEOUT must be a Postgres interval such as '3s' or '500ms', got #{lock_timeout.inspect}")
    end

    # session_token is written by FixedSessions::Creator and nothing else, so it
    # marks exactly the rows the bug could have produced. Legacy fixed sessions
    # took their times from the client and are left alone.
    scope = FixedSession.where.not(session_token: nil).order(:id)

    if ENV.key?('SESSION_IDS')
      ids = ENV['SESSION_IDS'].to_s.split(',').map(&:strip)
      unless ids.any? && ids.all? { |id| id.match?(/\A\d+\z/) }
        abort("SESSION_IDS must be comma-separated integers, got #{ENV['SESSION_IDS'].inspect}")
      end
      scope = scope.where(id: ids.map(&:to_i))
    end

    # One probe per stream per end on (stream_id, time_with_time_zone): equality
    # on stream_id plus ORDER BY ... LIMIT 1 is a single index descent, so no
    # time window is needed to bound it. Per stream on purpose — with
    # `stream_id IN (...)` Postgres cannot walk the index in time order across
    # several streams and would read and sort every measurement of the session.
    #
    # No lower bound either: the parser accepts any reading after 2020 (the JSON
    # path, any at all), and ingest already moved start back to such a reading.
    # Ignoring it here would "repair" a start this bug never touched.
    measurement_time = lambda do |session, direction|
      times =
        session.streams.pluck(:id).filter_map do |stream_id|
          FixedMeasurement
            .where(stream_id: stream_id)
            .order(time_with_time_zone: direction)
            .limit(1)
            .pick(:time)
        end

      direction == :asc ? times.min : times.max
    end

    target_times = lambda do |session|
      created_local = Utils.to_local_as_utc(session.created_at, session.time_zone)
      first_time = measurement_time.call(session, :asc)
      last_time = measurement_time.call(session, :desc)

      [
        [created_local, first_time].compact.min,
        [created_local, last_time].compact.max,
      ]
    end

    off = ->(stored, target) { stored.nil? || (stored - target).abs > tolerance }

    format_time = ->(time) { time&.strftime('%F %T') || 'nil' }

    checked = 0
    repaired = 0
    skipped_locked = []

    puts "#{scope.count} v3 fixed sessions to check#{' — DRY_RUN, nothing written' if dry_run}"

    scope.find_each do |candidate|
      checked += 1

      begin
        Session.transaction do
          ActiveRecord::Base.connection.execute("SET LOCAL lock_timeout = '#{lock_timeout}'") unless dry_run

          # Locked before the measurement bounds are read, so an upload that
          # commits first is seen, and one that commits after finds the repaired
          # row. update_timestamps_after_ingest! only ever moves end forward, so a
          # later upload cannot undo the repair.
          session = dry_run ? candidate : candidate.lock!
          start_target, end_target = target_times.call(session)

          next unless off.call(session.start_time_local, start_target) ||
                      off.call(session.end_time_local, end_target)

          puts format(
            '%<id>d %<zone>s  start %<s0>s -> %<s1>s  end %<e0>s -> %<e1>s',
            id: session.id,
            zone: session.time_zone,
            s0: format_time.call(session.start_time_local),
            s1: format_time.call(start_target),
            e0: format_time.call(session.end_time_local),
            e1: format_time.call(end_target),
          )
          repaired += 1
          next if dry_run

          # update_columns: no callbacks, no updated_at, no version bump — the
          # repair is not a user edit and must not push the session to clients.
          # The targets are already local wall clocks labelled UTC, which is what
          # the columns hold; update_columns skips Session#convert_time, which
          # would be a no-op on them anyway.
          session.update_columns(start_time_local: start_target, end_time_local: end_target)
        end
      rescue ActiveRecord::LockWaitTimeout
        skipped_locked << candidate.id
      end

      sleep pause unless dry_run
    end

    verb = dry_run ? 'would repair' : 'repaired'
    puts "Checked #{checked}, #{verb} #{repaired}."
    if skipped_locked.any?
      puts "Skipped #{skipped_locked.size} locked by an upload — rerun: SESSION_IDS=#{skipped_locked.join(',')}"
    end
  end
end
