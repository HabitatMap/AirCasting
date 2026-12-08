module Api
  class CreateThresholdAlert
    def initialize(contract:, user:, streams_repository: StreamsRepository.new)
      @contract = contract
      @user = user
      @streams_repository = streams_repository
    end

    def call
      return Failure.new(contract.errors.to_h) if contract.failure?
      # Alerts exist for fixed sessions only. A mobile session was accepted by
      # accident before; an unknown one crashed on `nil.id` (500).
      return Failure.new(session_uuid: ['fixed session not found']) unless stream

      alert =
        ThresholdAlert.create(
          user_id: user.id,
          session_uuid: data[:session_uuid],
          sensor_name: data[:sensor_name],
          threshold_value: data[:threshold_value],
          frequency: data[:frequency],
          timezone_offset: data[:timezone_offset],
          stream_id: stream.id,
          direction: ThresholdAlert.directions[:above],
        )

      if alert.persisted?
        Success.new(alert.id)
      else
        Failure.new(['something went wrong'])
      end
    end

    private

    attr_reader :contract, :user, :streams_repository

    def data
      contract.to_h
    end

    def stream
      @stream ||= streams_repository.find_fixed_by_session_uuid_and_sensor_name(
        session_uuid: data[:session_uuid],
        sensor_name: data[:sensor_name],
      )
    end
  end
end
