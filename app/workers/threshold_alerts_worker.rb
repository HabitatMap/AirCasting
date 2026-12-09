require 'sidekiq-scheduler'

class ThresholdAlertsWorker
  include Sidekiq::Worker

  # The window starts at the last email, so readings taken during the cooldown
  # still count, or at the alert's creation if it never emailed. Not at the
  # last check: readings arrive late (buffered AirBeam uploads, hourly
  # government ingest), and one measured before the previous check but stored
  # after it would never be seen. Product call (2026-12-08): better an alert
  # about a reading from hours ago than none.
  # Without a cap, an alert that last emailed years ago scans years of
  # readings and emails about them as if they were new.
  # 25 h, not 24: a daily alert's first check after its cooldown runs up to one
  # schedule tick (10 min) late, and a 24 h cap would then cut off the readings
  # taken right after the last email.
  MAX_LOOKBACK = 25.hours

  def perform
    return unless A9n.sidekiq_threshold_exceeded_alerts_enabled

    current_time = Time.current

    (fixed_session_alerts.to_a + station_alerts.to_a).each do |alert|
      next if was_recently_sent?(alert, current_time)

      crossed = threshold_crossed?(alert, current_time)

      ActiveRecord::Base.transaction do
        alert.update!(last_check_at: current_time)

        alert.update!(last_email_at: current_time) if crossed
      end

      send_email(alert) if crossed
    end
  end

  private

  # Fixed sessions only. Legacy POST once accepted a mobile session by
  # accident; none exist in production (2026-12-04) and none are checked.
  def fixed_session_alerts
    ThresholdAlert
      .joins(:user, stream: :session)
      .where(sessions: { type: 'FixedSession' })
      .preload(stream: :session)
  end

  # Government stations, from /api/v3/stations/{uuid}/threshold_alerts.
  def station_alerts
    ThresholdAlert
      .joins(:user)
      .on_station_streams
      .preload(station_stream: %i[station stream_configuration])
  end

  def was_recently_sent?(alert, current_time)
    return false unless alert.last_email_at

    (alert.last_email_at + alert.frequency.hours) > current_time
  end

  # Strictly past the value in the alert's direction: a reading equal to the
  # threshold crosses neither way. No readings at all is not "below" — a
  # monitor that went quiet sends nothing.
  def threshold_crossed?(alert, current_time)
    time_to_compare = [
      alert.last_email_at || alert.created_at,
      current_time - MAX_LOOKBACK,
    ].max
    comparison = alert.below? ? 'value < ?' : 'value > ?'

    readings_since(alert, time_to_compare)
      .where(comparison, alert.threshold_value)
      .exists?
  end

  # Both columns hold the real instant (timestamptz), and both tables are
  # indexed on (stream, time).
  def readings_since(alert, time)
    if alert.station_stream_id
      StationMeasurement
        .where(station_stream_id: alert.station_stream_id)
        .where('measured_at >= ?', time)
    else
      FixedMeasurement
        .where(stream_id: alert.stream_id)
        .where('time_with_time_zone >= ?', time)
    end
  end

  def send_email(alert)
    title, sensor = title_and_sensor(alert)

    UserMailer
      .with(user: alert.user, title: title, sensor: sensor, direction: alert.direction)
      .threshold_exceeded_email
      .deliver_later
  end

  # A station stream is named as the explore endpoints name it
  # (`Government-PM2.5`), consistent with AirBeam sensor names in the subject.
  def title_and_sensor(alert)
    station_stream = alert.station_stream
    return [alert.stream.session.title, alert.stream.sensor_name] unless station_stream

    [
      station_stream.station&.title || station_stream.title,
      ::Explore::GovStationQuery.sensor_name(station_stream.stream_configuration.measurement_type),
    ]
  end
end
