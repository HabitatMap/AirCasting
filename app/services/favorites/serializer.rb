module Favorites
  class Serializer
    def call(items)
      items.map { |item| item(item) }
    end

    private

    def item(item)
      {
        uuid: item.uuid,
        source: item.source,
        session_type: item.session_type,
        title: item.title.to_s,
        provider: item.provider,
        latitude: item.latitude,
        longitude: item.longitude,
        time_zone: item.time_zone,
        device_model: item.device_model,
        is_indoor: item.is_indoor,
        tag_list: item.tag_list,
        is_active: item.is_active,
        is_available: item.is_available,
        streams: item.streams.map { |stream| stream(stream) }
      }
    end

    def stream(stream)
      {
        stream_id: stream.id,
        sensor_name: stream.sensor_name,
        measurement_type: stream.parameter,
        unit_symbol: stream.unit_symbol,
        last_measurement: last_measurement(stream),
        average_value: stream.average_value&.round
      }
    end

    def last_measurement(stream)
      return nil if stream.last_value.nil? || stream.last_measured_at.nil?

      { value: stream.last_value.round, time: stream.last_measured_at.to_i * 1_000 }
    end
  end
end
