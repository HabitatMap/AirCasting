require 'rails_helper'

describe ThresholdAlertsWorker do
  ActiveJob::Base.queue_adapter = :test

  let(:user) { create_user!(email: 'user@ex.com') }
  let(:stream) { create_stream!(session: session, sensor_name: 'PM2.5') }
  let(:timezone_offset) { -18_000 }
  let(:current_time) { Time.current }

  before { allow(Time).to receive(:current).and_return(current_time) }

  before do
    allow(A9n).to receive(:sidekiq_threshold_exceeded_alerts_enabled)
      .and_return(true)
  end

  def create_alert!(
    last_email_at:,
    last_check_at:,
    threshold_value: 10,
    frequency: 1,
    direction: 'above'
  )
    ThresholdAlert.create!(
      user: user,
      session_uuid: session.uuid,
      sensor_name: stream.sensor_name,
      threshold_value: threshold_value,
      frequency: frequency,
      direction: direction,
      last_email_at: last_email_at,
      last_check_at: last_check_at,
      timezone_offset: timezone_offset,
      stream: stream,
    )
  end

  def expect_email
    expect { subject.perform }.to have_enqueued_mail(
      UserMailer,
      :threshold_exceeded_email,
    )
  end

  def expect_no_email
    expect { subject.perform }.not_to have_enqueued_mail(
      UserMailer,
      :threshold_exceeded_email,
    )
  end

  shared_examples 'a threshold alert check' do
    context 'when measurement exceeds threshold value' do
      context 'when time passed since last email > frequency' do
        let!(:alert) do
          create_alert!(
            last_email_at: current_time - 70.minutes,
            last_check_at: current_time - 10.minutes,
          )
        end

        it 'sends alert email' do
          create_reading!(at: current_time - 20.minutes, value: 20)

          expect_email
        end

        it 'sends alert email when measurement is exactly at the comparison time' do
          create_reading!(at: alert.last_check_at, value: 20)

          expect_email
        end

        it 'does not send alert email when measurement is exactly at threshold value' do
          create_reading!(at: current_time - 20.minutes, value: 10)

          expect_no_email
        end
      end

      context 'when time passed since last email < frequency' do
        let!(:alert) do
          create_alert!(
            last_email_at: current_time - 10.minutes,
            last_check_at: current_time - 5.minutes,
          )
        end

        it 'does not send alert email' do
          create_reading!(at: current_time - 20.minutes, value: 20)

          expect_no_email
        end
      end

      context 'when time passed since last email is exactly at frequency' do
        let!(:alert) do
          create_alert!(
            last_email_at: current_time - 60.minutes,
            last_check_at: current_time - 10.minutes,
          )
        end

        it 'sends alert email' do
          create_reading!(at: current_time - 20.minutes, value: 20)

          expect_email
        end
      end
    end

    context 'when the last email was long ago' do
      let!(:alert) do
        create_alert!(
          last_email_at: current_time - 400.days,
          last_check_at: current_time - 10.minutes,
        )
      end

      it 'does not send alert email for a reading older than the lookback' do
        create_reading!(at: current_time - 2.days, value: 20)

        expect_no_email
      end

      it 'sends alert email for a reading within the lookback' do
        create_reading!(at: current_time - 2.hours, value: 20)

        expect_email
      end
    end

    context 'when the alert never emailed' do
      # Readings arrive late; the window must not start at the last check.
      it 'sends alert email for a reading measured before the last check' do
        alert = create_alert!(last_email_at: nil, last_check_at: current_time - 10.minutes)
        alert.update_columns(created_at: current_time - 3.days)
        create_reading!(at: current_time - 5.hours, value: 20)

        expect_email
      end

      it 'does not send alert email for a reading older than the lookback' do
        alert = create_alert!(last_email_at: nil, last_check_at: current_time - 10.minutes)
        alert.update_columns(created_at: current_time - 3.days)
        create_reading!(at: current_time - 2.days, value: 20)

        expect_no_email
      end

      it 'does not send alert email for a reading taken before the alert was created' do
        create_alert!(last_email_at: nil, last_check_at: nil)
        create_reading!(at: current_time - 2.hours, value: 20)

        expect_no_email
      end
    end

    context 'when a daily alert is first checked a tick after its cooldown' do
      # The worker skips the alert during the cooldown, so last_check_at stays
      # at the email time; the first check after it lands up to 10 min late.
      let(:last_email_at) { current_time - 24.hours - 8.minutes }
      let!(:alert) do
        create_alert!(
          frequency: 24,
          last_email_at: last_email_at,
          last_check_at: last_email_at,
        )
      end

      it 'sends alert email for a reading taken just after the last email' do
        create_reading!(at: last_email_at + 5.minutes, value: 20)

        expect_email
      end
    end

    context 'when measurements do not exceed threshold value' do
      let!(:alert) do
        create_alert!(
          threshold_value: 30,
          last_email_at: current_time - 70.minutes,
          last_check_at: current_time - 10.minutes,
        )
      end

      it 'does not send alert email' do
        create_reading!(at: current_time - 20.minutes, value: 20)

        expect_no_email
      end
    end

    context 'with a below alert' do
      let!(:alert) do
        create_alert!(
          direction: 'below',
          threshold_value: 10,
          last_email_at: current_time - 70.minutes,
          last_check_at: current_time - 10.minutes,
        )
      end

      it 'sends the dropped-below email for a reading under the value' do
        create_reading!(at: current_time - 20.minutes, value: 4)

        expect { subject.perform }.to have_enqueued_mail(UserMailer, :threshold_exceeded_email)
          .with(a_hash_including(params: a_hash_including(direction: 'below')))
      end

      it 'does not send alert email for a reading exactly at the value' do
        create_reading!(at: current_time - 20.minutes, value: 10)

        expect_no_email
      end

      it 'does not send alert email for a reading above the value' do
        create_reading!(at: current_time - 20.minutes, value: 40)

        expect_no_email
      end

      it 'does not send alert email when there are no readings at all' do
        expect_no_email
      end

      it 'respects the cooldown like an above alert' do
        alert.update!(last_email_at: current_time - 10.minutes)
        create_reading!(at: current_time - 5.minutes, value: 4)

        expect_no_email
      end
    end
  end

  # Alerts are for fixed sessions only; legacy POST once accepted a mobile
  # session by accident.
  context 'with a mobile session' do
    let(:session) { create_session!(user: user, title: 'Session Title') }

    it 'ignores the alert' do
      create_alert!(
        last_email_at: current_time - 70.minutes,
        last_check_at: current_time - 10.minutes,
      )
      create_measurement!(
        stream: stream,
        time: current_time + timezone_offset,
        time_with_time_zone: current_time - 20.minutes,
        value: 20,
      )

      expect_no_email
    end
  end

  context 'with a fixed session' do
    let(:session) { create_fixed_session!(user: user, title: 'Session Title') }

    # Fixed ingest writes only fixed_measurements since #1067; the worker read
    # measurements and never fired for fixed sessions.
    def create_reading!(at:, value:)
      create(
        :fixed_measurement,
        stream: stream,
        time: at,
        time_with_time_zone: at,
        value: value,
      )
    end

    it_behaves_like 'a threshold alert check'

    it 'ignores a fixed stream reading in the measurements table' do
      create_alert!(
        last_email_at: current_time - 70.minutes,
        last_check_at: current_time - 10.minutes,
      )
      create_measurement!(
        stream: stream,
        time: current_time,
        time_with_time_zone: current_time - 20.minutes,
        value: 20,
      )

      expect_no_email
    end
  end

  # Alerts from /api/v3/stations/{uuid}/threshold_alerts, read from
  # station_measurements.
  context 'with a government station' do
    let(:station) { create(:station, title: 'Bklyn - PS274') }
    let(:station_stream) { create(:station_stream, station: station, source: station.source) }

    def create_station_alert!(direction: 'above', last_email_at: current_time - 70.minutes)
      ThresholdAlert.create!(
        user: user, station_stream: station_stream, direction: direction,
        threshold_value: 10, frequency: 1, last_email_at: last_email_at,
        last_check_at: current_time - 10.minutes, timezone_offset: 0,
        session_uuid: station_stream.uuid, sensor_name: 'Government-PM2.5',
      )
    end

    def create_station_reading!(at:, value:)
      create(:station_measurement, station_stream: station_stream, measured_at: at, value: value)
    end

    it 'sends the email with the station title and the Government- sensor name' do
      create_station_alert!
      create_station_reading!(at: current_time - 20.minutes, value: 20)

      expect { subject.perform }.to have_enqueued_mail(UserMailer, :threshold_exceeded_email)
        .with(a_hash_including(params: a_hash_including(
          title: 'Bklyn - PS274', sensor: 'Government-PM2.5', direction: 'above',
        )))
    end

    it 'fires a below alert for a reading under the value' do
      create_station_alert!(direction: 'below')
      create_station_reading!(at: current_time - 20.minutes, value: 4)

      expect_email
    end

    it 'does not send for a reading at or past the value the other way' do
      create_station_alert!
      create_station_reading!(at: current_time - 20.minutes, value: 10)

      expect_no_email
    end

    it 'respects the cooldown' do
      create_station_alert!(last_email_at: current_time - 10.minutes)
      create_station_reading!(at: current_time - 5.minutes, value: 20)

      expect_no_email
    end

    # Gov readings arrive hourly and late; a never-emailed alert must still
    # see one measured before its last check.
    it 'catches a late reading for an alert that never emailed' do
      alert = create_station_alert!(last_email_at: nil)
      alert.update_columns(created_at: current_time - 3.days)
      create_station_reading!(at: current_time - 3.hours, value: 20)

      expect_email
    end

    it 'does not send for a reading older than the lookback' do
      alert = create_station_alert!(last_email_at: nil)
      alert.update_columns(created_at: current_time - 3.days)
      create_station_reading!(at: current_time - 2.days, value: 20)

      expect_no_email
    end
  end
end
