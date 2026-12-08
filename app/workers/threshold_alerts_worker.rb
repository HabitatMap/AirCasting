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
    alerts =
      ThresholdAlert.joins(:user, stream: :session).preload(stream: :session)

    alerts.each do |alert|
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

    measurements_for(alert.stream)
      .where(stream_id: alert.stream_id)
      .where('time_with_time_zone >= ?', time_to_compare)
      .where(comparison, alert.threshold_value)
      .exists?
  end

  # Fixed sessions have written only fixed_measurements since #1067
  # (2025-09-23); mobile sessions still write measurements.
  def measurements_for(stream)
    stream.fixed? ? FixedMeasurement : Measurement
  end

  def send_email(alert)
    user = alert.user
    title = alert.stream.session.title
    sensor = alert.stream.sensor_name

    UserMailer
      .with(user: user, title: title, sensor: sensor, direction: alert.direction)
      .threshold_exceeded_email
      .deliver_later
  end
end
