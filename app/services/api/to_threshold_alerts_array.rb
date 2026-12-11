module Api
  class ToThresholdAlertsArray
    def initialize(alerts:)
      @alerts = alerts
    end

    def call
      alerts.map do |alert|
        {
          id: alert.id,
          session_uuid: legacy_session_uuid(alert),
          sensor_name: alert.sensor_name,
          threshold_value: alert.threshold_value,
          frequency: alert.frequency,
          timezone_offset: alert.timezone_offset,
        }
      end
    end

    private

    attr_reader :alerts

    # A station alert stores its station's uuid; shipped apps know the station
    # stream's, which is its legacy gov session's uuid.
    def legacy_session_uuid(alert)
      alert.station_stream ? alert.station_stream.uuid : alert.session_uuid
    end
  end
end
