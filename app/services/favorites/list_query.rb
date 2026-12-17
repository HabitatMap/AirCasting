module Favorites
  # `is_available`: whether Favorites::TargetResolver would accept the favourite
  # today.
  class ListQuery
    AIRBEAM = Explore::AirbeamItemsQuery::SOURCE
    GOVERNMENT = Explore::GovItemsQuery::SOURCE
    ACTIVE_FOR = FixedSession::ACTIVE_FOR

    SESSION_COLUMNS = {
      session_id: 'sessions.id',
      uuid: 'sessions.uuid',
      title: 'sessions.title',
      username: 'users.username',
      latitude: 'sessions.latitude',
      longitude: 'sessions.longitude',
      time_zone: 'sessions.time_zone',
      is_indoor: 'sessions.is_indoor',
      finished_at: 'sessions.finished_at',
      device_model: 'devices.model',
      stream_id: 'streams.id',
      sensor_name: 'streams.sensor_name',
      measurement_type: 'streams.measurement_type',
      unit_symbol: 'streams.unit_symbol',
      sensor_package_name: 'streams.sensor_package_name'
    }.freeze

    FIXED_COLUMNS = SESSION_COLUMNS.merge(
      last_measurement_at: 'sessions.last_measurement_at',
      last_measured_at: 'stream_value.measured_at',
      last_value: 'stream_value.value'
    ).freeze

    # Never `measurements` for mobile: too big to read per list.
    MOBILE_COLUMNS = SESSION_COLUMNS.merge(
      end_time_local: 'sessions.end_time_local',
      average_value: 'streams.average_value'
    ).freeze

    GOVERNMENT_COLUMNS = Explore::GovStationQuery::COLUMNS.merge(
      station_id: 'stations.id',
      excluded_reason: 'stations.excluded_reason'
    ).freeze

    CURRENT_VALUE_JOIN = Explore::CurrentValueJoin.sql(required: false).freeze

    # Explore::GovStationQuery's joins, LEFT so a station with no canonical
    # stream still answers a row. No Station.shown: excluded ones are listed.
    GOVERNMENT_JOINS = <<~SQL.freeze
      JOIN sources ON sources.id = stations.source_id
      LEFT JOIN (
        station_streams
        JOIN stream_configurations
          ON stream_configurations.id = station_streams.stream_configuration_id
         AND stream_configurations.canonical
      ) ON station_streams.station_id = stations.id
      LEFT JOIN station_measurements
        ON station_measurements.station_stream_id = station_streams.id
       AND station_measurements.measured_at = station_streams.last_measured_at
    SQL

    def call(user:, only: nil)
      favorites = only ? user.favorites.where(only) : user.favorites
      targets = favorites.ordered.pluck(:session_id, :station_id)

      sessions = classify_sessions(user, targets.filter_map(&:first))
      fixed_ids = sessions.filter_map { |id, (type, _)| id if type == FixedSession.name }
      mobile_ids = sessions.filter_map { |id, (type, _)| id if type == MobileSession.name }
      available = sessions.filter_map { |id, (_, ok)| id if ok }.to_set
      tags = tag_lists(sessions.keys)

      items = {}
      fixed(fixed_ids, tags, available).each { |id, item| items[[:session, id]] = item }
      mobile(mobile_ids, tags, available).each { |id, item| items[[:session, id]] = item }
      government(targets.filter_map(&:last)).each { |id, item| items[[:station, id]] = item }

      targets.filter_map do |session_id, station_id|
        session_id ? items[[:session, session_id]] : items[[:station, station_id]]
      end
    end

    private

    def classify_sessions(user, session_ids)
      return {} if session_ids.empty?

      rows = Session.where(id: session_ids).pluck(:id, :type, :user_id)
      others = rows.filter_map { |id, _, owner| id unless owner == user.id }
      public_ids =
        if others.empty?
          Set.new
        else
          Explore::AirbeamItemsQuery.public_scope.where(id: others).distinct.pluck('sessions.id').to_set
        end

      rows.to_h do |id, type, owner|
        [id, [type, owner == user.id || public_ids.include?(id)]]
      end
    end

    # `tag_list` ignores a preload; `tags` does not.
    def tag_lists(session_ids)
      return {} if session_ids.empty?

      Session.where(id: session_ids).includes(:tags).to_h do |session|
        [session.id, ActsAsTaggableOn::TagList.new(*session.tags.map(&:name)).to_s]
      end
    end

    def fixed(ids, tags, available)
      return {} if ids.empty?

      rows(
        FixedSession.where(id: ids).joins(:user).left_joins(:device, :streams).joins(CURRENT_VALUE_JOIN),
        FIXED_COLUMNS
      ).group_by { |row| row[:session_id] }.transform_values do |session_rows|
        session = session_rows.first

        session_item(
          session_rows,
          tags,
          available,
          session_type: 'fixed',
          is_active: active?(session[:finished_at], session[:last_measurement_at])
        ) do |row|
          { last_value: row[:last_value], last_measured_at: row[:last_measured_at] }
        end
      end
    end

    def mobile(ids, tags, available)
      return {} if ids.empty?

      rows(
        MobileSession.where(id: ids).joins(:user).left_joins(:device, :streams),
        MOBILE_COLUMNS
      ).group_by { |row| row[:session_id] }.transform_values do |session_rows|
        session = session_rows.first
        ended_at =
          session[:end_time_local] &&
          Utils.from_local_as_utc(session[:end_time_local], session[:time_zone])

        session_item(
          session_rows,
          tags,
          available,
          session_type: 'mobile',
          is_active: active?(session[:finished_at], ended_at)
        ) do |row|
          { average_value: row[:average_value] }
        end
      end
    end

    # Readings withheld, so a session made private later cannot leak them.
    def session_item(session_rows, tags, available, session_type:, is_active:)
      session = session_rows.first
      is_available = available.include?(session[:session_id])
      stream_rows = is_available ? session_rows.select { |row| row[:stream_id] } : []

      Item.new(
        source: AIRBEAM,
        session_type: session_type,
        uuid: session[:uuid],
        title: session[:title],
        provider: session[:username],
        latitude: session[:latitude]&.to_f,
        longitude: session[:longitude]&.to_f,
        time_zone: session[:time_zone],
        device_model: Explore::DeviceModel.call(
          device_model: session[:device_model],
          streams: stream_rows.map { |row| [row[:sensor_package_name], row[:sensor_name]] }
        ),
        is_indoor: session[:is_indoor] == true,
        tag_list: tags.fetch(session[:session_id], ''),
        is_active: is_active,
        is_available: is_available,
        streams: Explore::StreamOrder.call(
          stream_rows.map do |row|
            StreamItem.new(
              id: row[:stream_id],
              sensor_name: row[:sensor_name],
              parameter: row[:measurement_type],
              unit_symbol: row[:unit_symbol],
              **yield(row)
            )
          end
        )
      )
    end

    # Government data is public, so an unavailable station keeps its readings.
    def government(ids)
      return {} if ids.empty?

      scope = Station.where(id: ids).joins(GOVERNMENT_JOINS)

      rows(scope, GOVERNMENT_COLUMNS).group_by { |row| row[:station_id] }.transform_values do |station_rows|
        station = station_rows.first
        stream_rows = station_rows.select { |row| row[:stream_id] }
        last_measured_at = stream_rows.filter_map { |row| row[:last_measured_at] }.max

        Item.new(
          source: GOVERNMENT,
          session_type: 'fixed',
          uuid: station[:uuid],
          title: station[:title],
          provider: station[:provider],
          latitude: station[:latitude],
          longitude: station[:longitude],
          time_zone: station[:time_zone],
          device_model: nil,
          is_indoor: false,
          tag_list: '',
          is_active: last_measured_at.present? && last_measured_at > StationStream::ACTIVE_FOR.ago,
          is_available: station[:excluded_reason].nil? && stream_rows.any?,
          streams: Explore::StreamOrder.call(stream_rows.map { |row| government_stream(row) })
        )
      end
    end

    def government_stream(row)
      measurement_type = row[:measurement_type]

      StreamItem.new(
        id: row[:stream_id],
        sensor_name: Explore::GovStationQuery.sensor_name(measurement_type),
        parameter: Explore::Parameters.government_key(measurement_type),
        unit_symbol: row[:unit_symbol],
        last_value: row[:last_value],
        last_measured_at: row[:last_measured_at]
      )
    end

    def rows(scope, columns)
      scope.pluck(*columns.values).map { |row| columns.keys.zip(row).to_h }
    end

    # FixedSession.active on plucked columns. For mobile, `last_reading_at` is
    # the end time: the mobile ingester never updates `last_measurement_at`.
    def active?(finished_at, last_reading_at)
      finished_at.nil? && last_reading_at.present? && last_reading_at > ACTIVE_FOR.ago
    end
  end
end
