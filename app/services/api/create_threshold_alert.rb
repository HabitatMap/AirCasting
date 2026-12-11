module Api
  class CreateThresholdAlert
    def initialize(contract:, user:, streams_repository: StreamsRepository.new)
      @contract = contract
      @user = user
      @streams_repository = streams_repository
    end

    def call
      return Failure.new(contract.errors.to_h) if contract.failure?
      # Alerts exist for fixed sessions and government stations only. A mobile
      # session was accepted by accident before; an unknown one crashed on
      # `nil.id` (500).
      return Failure.new(session_uuid: ['fixed session not found']) unless target

      alert = ActiveRecord::Base.transaction do
        ThresholdAlerts::UserLock.acquire!(user)

        ThresholdAlert.create(
          user_id: user.id,
          sensor_name: data[:sensor_name],
          threshold_value: data[:threshold_value],
          frequency: data[:frequency],
          timezone_offset: data[:timezone_offset],
          direction: ThresholdAlert.directions[:above],
          **target,
        )
      end

      if alert.persisted?
        Success.new(alert.id)
      else
        Failure.new(['something went wrong'])
      end
    rescue ActiveRecord::LockWaitTimeout
      Failure.new(['something went wrong'])
    end

    private

    attr_reader :contract, :user, :streams_repository

    def data
      contract.to_h
    end

    # What the alert points at, or nil.
    #
    # A shipped app addresses a government station by the uuid of its legacy
    # gov session, which is the uuid of the station stream that replaced it.
    # The alert goes on that station stream with the station's uuid as
    # session_uuid, exactly as /api/v3/stations/{uuid}/threshold_alerts stores
    # it, so both APIs see one alert. A legacy gov session whose station stream
    # was folded away, or has no station, falls through to its legacy stream.
    def target
      @target ||=
        if station_stream
          { station_stream_id: station_stream.id, session_uuid: station_stream.station.uuid }
        elsif stream
          { stream_id: stream.id, session_uuid: data[:session_uuid] }
        end
    end

    # A malformed uuid casts to nil, so find_by finds nothing.
    def station_stream
      return @station_stream if defined?(@station_stream)

      candidate = StationStream.includes(:station, :stream_configuration).find_by(uuid: data[:session_uuid])
      @station_stream = candidate if candidate&.station && gov_sensor_name_of?(candidate)
    end

    def gov_sensor_name_of?(station_stream)
      data[:sensor_name] == "Government-#{station_stream.stream_configuration.measurement_type}"
    end

    def stream
      streams_repository.find_fixed_by_session_uuid_and_sensor_name(
        session_uuid: data[:session_uuid],
        sensor_name: data[:sensor_name],
      )
    end
  end
end
