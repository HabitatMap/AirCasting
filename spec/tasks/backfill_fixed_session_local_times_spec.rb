require 'rails_helper'
require 'rake'

# Every session below is built the way the buggy FixedSessions::Creator left it:
# start and end set to the UTC wall clock at creation, then moved only by ingest
# (start earlier, end later). The expected values are what the fixed creator
# would have produced: the creation instant in the session's zone, widened to the
# first and last measurement.
describe 'fixed_sessions:backfill_local_times' do
  def task_name
    'fixed_sessions:backfill_local_times'
  end

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?(task_name)
  end

  def run_task(env = {})
    env.each { |key, value| ENV[key.to_s] = value.to_s }

    original_stdout, original_stderr = $stdout, $stderr
    captured = StringIO.new
    $stdout = captured
    $stderr = StringIO.new
    begin
      Rake::Task[task_name].reenable
      Rake::Task[task_name].invoke
      captured.string
    ensure
      $stdout, $stderr = original_stdout, original_stderr
      env.each_key { |key| ENV.delete(key.to_s) }
    end
  end

  # Times are strings so the spec states the stored numerals outright.
  def v3_session(time_zone:, created_at:, start_time_local:, end_time_local:)
    session =
      create(
        :fixed_session,
        time_zone: time_zone,
        session_token: SecureRandom.hex(16),
        start_time_local: start_time_local,
        end_time_local: end_time_local,
      )
    session.update_columns(created_at: Time.utc(*created_at))
    session
  end

  def measure(session, *local_times)
    stream = create(:stream, :fixed, session: session)
    local_times.each { |time| create(:fixed_measurement, stream: stream, time: time) }
  end

  it 'pulls a stuck end back to the last measurement, west of UTC' do
    # The reported session 1979819: NY, created 14:44:00.8Z = 09:44 local, one
    # reading at 09:44. Start was healed by ingest; end stayed on the UTC clock.
    session = v3_session(
      time_zone: 'America/New_York',
      created_at: [2026, 11, 18, 14, 44, 0.8],
      start_time_local: '2026-11-18 09:44:00',
      end_time_local: '2026-11-18 14:44:00',
    )
    measure(session, '2026-11-18 09:44:00')

    run_task

    session.reload
    expect(session.start_time_local).to eq(Time.utc(2026, 11, 18, 9, 44, 0))
    expect(session.end_time_local).to eq(Time.utc(2026, 11, 18, 9, 44, 0))
  end

  it 'moves a too-early start up to creation, east of UTC' do
    # Warsaw is UTC+2 in June: created 10:29:29Z = 12:29:29 local. Ingest healed
    # end (12:33) but could never move start later.
    session = v3_session(
      time_zone: 'Europe/Warsaw',
      created_at: [2026, 6, 11, 10, 29, 29],
      start_time_local: '2026-06-11 10:29:29',
      end_time_local: '2026-06-11 12:33:00',
    )
    measure(session, '2026-06-11 12:30:00', '2026-06-11 12:33:00')

    run_task

    session.reload
    expect(session.start_time_local).to eq(Time.utc(2026, 6, 11, 12, 29, 29))
    expect(session.end_time_local).to eq(Time.utc(2026, 6, 11, 12, 33, 0))
  end

  it 'keeps a first measurement earlier than creation as the start' do
    # A reading stamped before the create call is legitimate data; the target
    # is widened to it rather than clamped to creation.
    session = v3_session(
      time_zone: 'Europe/Warsaw',
      created_at: [2026, 6, 11, 10, 29, 29],
      start_time_local: '2026-06-11 10:29:29',
      end_time_local: '2026-06-11 12:33:00',
    )
    measure(session, '2026-06-11 12:20:00', '2026-06-11 12:33:00')

    run_task

    expect(session.reload.start_time_local).to eq(Time.utc(2026, 6, 11, 12, 20, 0))
  end

  it 'keeps a reading from well before creation as the start' do
    # A Mini with a wrong but plausible clock can upload readings dated weeks
    # before the session existed; ingest moves start back to them, and the
    # parser only rejects pre-2020. The backfill must agree with ingest, not
    # pull such a start forward to creation.
    session = v3_session(
      time_zone: 'Europe/Warsaw',
      created_at: [2026, 6, 11, 10, 29, 29],
      start_time_local: '2026-06-01 08:00:00',
      end_time_local: '2026-06-11 12:33:00',
    )
    measure(session, '2026-06-01 08:00:00', '2026-06-11 12:33:00')

    output = run_task

    session.reload
    expect(session.start_time_local).to eq(Time.utc(2026, 6, 1, 8, 0, 0))
    expect(session.end_time_local).to eq(Time.utc(2026, 6, 11, 12, 33, 0))
    expect(output).to include('Checked 1, repaired 0.')
  end

  it 'takes start and end across all streams, not just one' do
    # Each stream is probed separately; the earliest first and the latest last
    # win, whichever stream they come from.
    session = v3_session(
      time_zone: 'America/New_York',
      created_at: [2026, 11, 18, 14, 44, 0],
      start_time_local: '2026-11-18 09:44:00',
      end_time_local: '2026-11-18 14:44:00',
    )
    measure(session, '2026-11-18 09:44:00', '2026-11-18 10:00:00')
    measure(session, '2026-11-18 09:40:00', '2026-11-18 10:30:00')

    run_task

    session.reload
    expect(session.start_time_local).to eq(Time.utc(2026, 11, 18, 9, 40, 0))
    expect(session.end_time_local).to eq(Time.utc(2026, 11, 18, 10, 30, 0))
  end

  it 'sets both times to creation when there are no measurements' do
    # Phoenix is UTC-7 all year: created 18:37Z = 11:37 local.
    session = v3_session(
      time_zone: 'America/Phoenix',
      created_at: [2026, 8, 11, 18, 37, 0],
      start_time_local: '2026-08-11 18:37:00',
      end_time_local: '2026-08-11 18:37:00',
    )

    run_task

    session.reload
    expect(session.start_time_local).to eq(Time.utc(2026, 8, 11, 11, 37, 0))
    expect(session.end_time_local).to eq(Time.utc(2026, 8, 11, 11, 37, 0))
  end

  it 'leaves a correct session alone, including sub-minute leftovers' do
    # Pre-#1237 ingest set end straight from a minute-aligned reading, so end
    # can sit a few seconds before creation. Harmless, and not rewritten.
    session = v3_session(
      time_zone: 'America/New_York',
      created_at: [2026, 5, 27, 15, 20, 13],
      start_time_local: '2026-05-27 11:20:00',
      end_time_local: '2026-05-27 11:20:00',
    )
    measure(session, '2026-05-27 11:20:00')

    output = run_task

    session.reload
    expect(session.start_time_local).to eq(Time.utc(2026, 5, 27, 11, 20, 0))
    expect(session.end_time_local).to eq(Time.utc(2026, 5, 27, 11, 20, 0))
    expect(output).to include('Checked 1, repaired 0.')
  end

  it 'ignores legacy fixed sessions, whose times came from the client' do
    legacy = create(
      :fixed_session,
      time_zone: 'America/New_York',
      start_time_local: '2026-11-18 14:44:00',
      end_time_local: '2026-11-18 14:44:00',
    )

    run_task

    expect(legacy.reload.end_time_local).to eq(Time.utc(2026, 11, 18, 14, 44, 0))
  end

  it 'does not bump version or updated_at' do
    session = v3_session(
      time_zone: 'America/Phoenix',
      created_at: [2026, 8, 11, 18, 37, 0],
      start_time_local: '2026-08-11 18:37:00',
      end_time_local: '2026-08-11 18:37:00',
    )
    session.update_columns(version: 3, updated_at: Time.utc(2026, 8, 11))

    run_task

    session.reload
    expect(session.end_time_local).to eq(Time.utc(2026, 8, 11, 11, 37, 0))
    expect(session.version).to eq(3)
    expect(session.updated_at).to eq(Time.utc(2026, 8, 11))
  end

  it 'is idempotent' do
    session = v3_session(
      time_zone: 'America/Phoenix',
      created_at: [2026, 8, 11, 18, 37, 0],
      start_time_local: '2026-08-11 18:37:00',
      end_time_local: '2026-08-11 18:37:00',
    )

    run_task
    output = run_task

    expect(output).to include('Checked 1, repaired 0.')
    expect(session.reload.end_time_local).to eq(Time.utc(2026, 8, 11, 11, 37, 0))
  end

  describe 'operator controls' do
    let!(:session) do
      v3_session(
        time_zone: 'America/Phoenix',
        created_at: [2026, 8, 11, 18, 37, 0],
        start_time_local: '2026-08-11 18:37:00',
        end_time_local: '2026-08-11 18:37:00',
      )
    end

    it 'writes nothing under DRY_RUN, and prints the planned change' do
      output = run_task('DRY_RUN' => '1')

      expect(session.reload.end_time_local).to eq(Time.utc(2026, 8, 11, 18, 37, 0))
      expect(output).to include(
        "#{session.id} America/Phoenix  start 2026-08-11 18:37:00 -> 2026-08-11 11:37:00  " \
        'end 2026-08-11 18:37:00 -> 2026-08-11 11:37:00',
      )
      expect(output).to include('Checked 1, would repair 1.')
    end

    it 'touches only SESSION_IDS when given' do
      other = v3_session(
        time_zone: 'America/Phoenix',
        created_at: [2026, 8, 11, 18, 37, 0],
        start_time_local: '2026-08-11 18:37:00',
        end_time_local: '2026-08-11 18:37:00',
      )

      run_task('SESSION_IDS' => session.id)

      expect(session.reload.end_time_local).to eq(Time.utc(2026, 8, 11, 11, 37, 0))
      expect(other.reload.end_time_local).to eq(Time.utc(2026, 8, 11, 18, 37, 0))
    end

    it 'refuses malformed SESSION_IDS rather than running unbounded' do
      expect { run_task('SESSION_IDS' => '') }.to raise_error(SystemExit)
      expect(session.reload.end_time_local).to eq(Time.utc(2026, 8, 11, 18, 37, 0))
    end

    it 'refuses a LOCK_TIMEOUT that is not a Postgres interval' do
      expect { run_task('LOCK_TIMEOUT' => "3s'; --") }.to raise_error(SystemExit)
      expect(session.reload.end_time_local).to eq(Time.utc(2026, 8, 11, 18, 37, 0))
    end
  end
end
