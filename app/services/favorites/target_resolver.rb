module Favorites
  # Same visibility as Explore, so "See details" on a favourite opens.
  class TargetResolver
    UUID_FORMAT = Explore::StationQuery::UUID_FORMAT

    def call(user:, uuid:)
      uuid = uuid.to_s
      station_id = station_id(uuid)
      return { station_id: station_id } if station_id

      session_id = own_session_id(user, uuid) || public_session_id(uuid)
      return { session_id: session_id } if session_id

      nil
    end

    private

    def station_id(uuid)
      return nil unless UUID_FORMAT.match?(uuid)

      Station
        .shown
        .where(uuid: uuid)
        .where(
          StationStream
            .joins(:stream_configuration)
            .where('station_streams.station_id = stations.id')
            .where(stream_configurations: { canonical: true })
            .arel
            .exists,
        )
        .pick(:id)
    end

    # Session uuids are stored in mixed case; LOWER matches
    # index_sessions_on_lower_uuid.
    def own_session_id(user, uuid)
      user.sessions.where('LOWER(sessions.uuid) = ?', uuid.downcase).pick(:id)
    end

    def public_session_id(uuid)
      Explore::AirbeamItemsQuery
        .public_scope
        .where('LOWER(sessions.uuid) = ?', uuid.downcase)
        .pick('sessions.id')
    end
  end
end
