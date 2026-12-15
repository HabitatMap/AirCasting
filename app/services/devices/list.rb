module Devices
  # All the caller's AirBeams for the AirBeam management screen, most recently
  # used (newest measurement) first; those with no measurements come last,
  # `last_used_at` null, by id. The phone-microphone row is left out
  # (Device.airbeams).
  #
  # A device row is created only by a session create, so one without sessions
  # had them all deleted (`deleted_sessions` carries no device_id), or is an
  # orphan of the 2026-08 per-user split. Listed anyway: the owner may still
  # want to see or rename it.
  class List
    def initialize(
      user:,
      serializer: Serializer.new,
      devices_repository: DevicesRepository.new
    )
      @user = user
      @serializer = serializer
      @devices_repository = devices_repository
    end

    def call
      devices = devices_repository.airbeams_for_user(user_id: user.id).to_a
      last_used_at =
        devices_repository.last_used_at_by_device_id(device_ids: devices.map(&:id))

      devices
        .sort_by { |device| sort_key(last_used_at[device.id], device) }
        .map { |device| serializer.call(device, last_used_at: last_used_at[device.id]) }
    end

    private

    attr_reader :user, :serializer, :devices_repository

    # Newest first, never-used last, id breaks ties so the order is stable.
    def sort_key(last_used_at, device)
      last_used_at ? [0, -last_used_at.to_r, device.id] : [1, 0, device.id]
    end
  end
end
