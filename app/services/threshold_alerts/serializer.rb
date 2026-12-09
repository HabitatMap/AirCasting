module ThresholdAlerts
  # One entry per stream that has at least one alert, sorted by sensor name:
  #
  #   { sensor_name:, above: { threshold_value:, frequency: } | nil, below: ... }
  #
  # No alert ids. The v3 endpoints address alerts by (session or station,
  # sensor_name, direction), and an id would only invite a client to hand a
  # 'below' id to the legacy DELETE.
  class Serializer
    def call(alerts, target)
      alerts
        .group_by { |alert| target.name_of(alert) }
        .sort_by(&:first)
        .map do |sensor_name, rows|
          by_direction = rows.index_by(&:direction)
          {
            sensor_name: sensor_name,
            above: setting(by_direction['above']),
            below: setting(by_direction['below']),
          }
        end
    end

    private

    def setting(alert)
      return nil unless alert

      { threshold_value: alert.threshold_value, frequency: alert.frequency }
    end
  end
end
