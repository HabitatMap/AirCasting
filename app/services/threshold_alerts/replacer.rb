module ThresholdAlerts
  # Makes the caller's alerts on one session exactly the given set: rows for a
  # (stream, direction) not in the set are deleted, existing ones updated in
  # place, missing ones created.
  #
  # Updated in place rather than delete + insert so `last_email_at` and
  # `last_check_at` survive a re-save: re-saving unchanged settings must not
  # reset the email cooldown or the worker's search window.
  class Replacer
    def call(user:, session:, alerts:)
      streams = session.streams.where(sensor_name: alerts.map { |a| a[:sensor_name] }).index_by(&:sensor_name)
      sensor_names = streams.values.to_h { |stream| [stream.id, stream.sensor_name] }
      wanted = desired(alerts, streams)

      ActiveRecord::Base.transaction do
        UserLock.acquire!(user)

        session_alerts(user, session).each do |alert|
          setting = wanted.delete([alert.stream_id, alert.direction])
          setting ? alert.update!(setting) : alert.destroy!
        end

        wanted.each do |(stream_id, direction), setting|
          user.threshold_alerts.create!(
            stream_id: stream_id,
            direction: direction,
            session_uuid: session.uuid,
            sensor_name: sensor_names.fetch(stream_id),
            timezone_offset: 0,
            **setting,
          )
        end
      end

      Success.new(alerts: session_alerts(user, session).includes(:stream).to_a)
    rescue ActiveRecord::LockWaitTimeout
      Failure.new(
        error_code: ErrorCodes::TRY_AGAIN_LATER,
        message: 'Another change to these alerts is in progress; retry',
      )
    end

    private

    # { [stream_id, 'above' | 'below'] => { threshold_value:, frequency: } }
    def desired(alerts, streams)
      alerts.each_with_object({}) do |alert, acc|
        stream = streams.fetch(alert[:sensor_name])

        ThresholdAlert.directions.each_key do |direction|
          setting = alert[direction.to_sym]
          next unless setting

          acc[[stream.id, direction]] = setting.slice(:threshold_value, :frequency)
        end
      end
    end

    def session_alerts(user, session)
      user.threshold_alerts.where(stream_id: session.streams.select(:id))
    end
  end
end
