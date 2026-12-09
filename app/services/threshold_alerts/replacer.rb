module ThresholdAlerts
  # Makes the caller's alerts on one target (a fixed session or a government
  # station, see ThresholdAlerts::Target) exactly the given set: rows for a
  # (stream, direction) not in the set are deleted, existing ones updated in
  # place, missing ones created.
  #
  # Updated in place rather than delete + insert so `last_email_at` and
  # `last_check_at` survive a re-save: re-saving unchanged settings must not
  # reset the email cooldown or the worker's search window.
  class Replacer
    def call(user:, target:, alerts:)
      wanted = desired(alerts, target)

      ActiveRecord::Base.transaction do
        UserLock.acquire!(user)

        target.alerts_of(user).each do |alert|
          setting = wanted.delete([alert[target.column], alert.direction])
          setting ? alert.update!(setting) : alert.destroy!
        end

        wanted.each do |(id, direction), setting|
          user.threshold_alerts.create!(
            **target.attributes_for(id),
            direction: direction,
            timezone_offset: 0,
            **setting,
          )
        end
      end

      Success.new(alerts: target.alerts_of(user).to_a)
    rescue ActiveRecord::LockWaitTimeout
      Failure.new(
        error_code: ErrorCodes::TRY_AGAIN_LATER,
        message: 'Another change to these alerts is in progress; retry',
      )
    end

    private

    # { [stream_id, 'above' | 'below'] => { threshold_value:, frequency: } }
    def desired(alerts, target)
      alerts.each_with_object({}) do |alert, acc|
        id = target.ids_by_name.fetch(alert[:sensor_name])

        ThresholdAlert.directions.each_key do |direction|
          setting = alert[direction.to_sym]
          next unless setting

          acc[[id, direction]] = setting.slice(:threshold_value, :frequency)
        end
      end
    end
  end
end
