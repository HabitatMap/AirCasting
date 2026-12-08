module ThresholdAlerts
  # Makes the caller's alerts on one session exactly the given set: rows for a
  # (stream, direction) not in the set are deleted, existing ones updated in
  # place, missing ones created.
  #
  # Updated in place rather than delete + insert so `last_email_at` and
  # `last_check_at` survive a re-save: re-saving unchanged settings must not
  # reset the email cooldown or the worker's search window.
  class Replacer
    # 0x54414C52 == "TALR", so a user id cannot collide with another advisory
    # lock in the cluster (the mobile ingester uses "MEAS").
    ADVISORY_LOCK_NAMESPACE = 0x54414C52

    # Two saves from the same user at once is a double tap, not real
    # contention; anything longer than this is a stuck transaction.
    LOCK_TIMEOUT = '3s'.freeze

    def call(user:, session:, alerts:)
      streams = session.streams.where(sensor_name: alerts.map { |a| a[:sensor_name] }).index_by(&:sensor_name)
      sensor_names = streams.values.to_h { |stream| [stream.id, stream.sensor_name] }
      wanted = desired(alerts, streams)

      ActiveRecord::Base.transaction do
        lock_user(user)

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
    rescue ActiveRecord::LockWaitTimeout, ActiveRecord::RecordNotUnique
      # RecordNotUnique: a legacy POST created the same 'above' row between our
      # read and our insert. Retrying sees it and updates it instead.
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

    # SET LOCAL and the xact lock both end with the transaction, so neither
    # leaks onto a pooled connection.
    def lock_user(user)
      connection = ActiveRecord::Base.connection
      connection.execute("SET LOCAL lock_timeout = '#{LOCK_TIMEOUT}'")
      connection.execute("SELECT pg_advisory_xact_lock(#{ADVISORY_LOCK_NAMESPACE}, #{user.id.to_i})")
    end
  end
end
