module ThresholdAlerts
  # What one set of alerts covers: the streams of a fixed AirBeam session,
  # or of a government station, addressed by sensor name.
  #
  # The two live in different tables — `streams` and `station_streams` — so an
  # alert points at one of them through `column`. Everything else (request and
  # response shape, validation, replace semantics) is the same for both.
  class Target
    attr_reader :column, :noun

    def self.fixed_session(session)
      new(
        column: :stream_id,
        noun: 'session',
        pairs: session.streams.pluck(:sensor_name, :id),
        session_uuid: session.uuid,
      )
    end

    # `streams` from Explore::StationStreamsQuery#government — the same
    # lookup the explore endpoints use, so any station the app can open, it
    # can set alerts on. Stored `session_uuid` is the station's uuid: the
    # group the client addresses, as a session is for AirBeam. `station_uuid`
    # has passed the query's format check, so downcasing makes it canonical.
    def self.station(streams, station_uuid)
      new(
        column: :station_stream_id,
        noun: 'station',
        pairs: streams.map { |stream| [stream.sensor_name, stream.id] },
        session_uuid: station_uuid.downcase,
      )
    end

    # `pairs` is [[sensor_name, id], ...] for every stream of the target. Two
    # streams can share a sensor name (a legacy find-or-create race, or old
    # data; see the duplicate-name request spec), so
    # names map to one id (the last, where new alerts go) while every id
    # stays in scope: alerts on the other stream are still listed, and
    # replaced away, as before targets existed.
    def initialize(column:, noun:, pairs:, session_uuid:)
      @column = column
      @noun = noun
      @ids_by_name = pairs.to_h
      @names_by_id = pairs.to_h { |name, id| [id, name] }
      @session_uuid = session_uuid
    end

    # sensor_name => the stream id a new alert is created on.
    attr_reader :ids_by_name

    def name_of(alert)
      @names_by_id.fetch(alert[column])
    end

    def alerts_of(user)
      user.threshold_alerts.where(column => @names_by_id.keys)
    end

    def attributes_for(id)
      { column => id, session_uuid: @session_uuid, sensor_name: @names_by_id.fetch(id) }
    end
  end
end
