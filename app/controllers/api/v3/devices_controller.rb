module Api
  module V3
    # The caller's AirBeams: list them, rename one.
    #
    # Addressed by `mac_address`, the id the app already holds from the BLE scan,
    # matched case-insensitively (DevicesRepository#find_airbeam). Only AirBeams:
    # the phone-microphone row answers 404 like an unknown mac.
    #
    # Rows are created only by POST /api/v3/fixed_sessions and
    # /api/v3/mobile_sessions, which name a new row `<Model>:<mac>` and never
    # write to an existing one; after that this controller is the only writer of
    # `name`. Renaming never touches `streams.sensor_package_name`: the sync
    # deletes match that string exactly.
    class DevicesController < BaseController
      DeviceErrorCodes = ::Devices::ErrorCodes

      before_action :authenticate_user_from_bearer_token
      before_action :require_authentication!

      def index
        render json: ::Devices::List.new(user: current_user).call, status: :ok
      end

      def update
        device = find_owned_device
        return device_not_found unless device

        contract = Api::UpdateDeviceContract.new.call(
          params.to_unsafe_h.deep_symbolize_keys.slice(:name),
        )
        return render_validation_error(contract.errors) if contract.failure?

        # Clearing the label resets it to the default a new device gets, so a
        # device never reads differently for having once been renamed.
        devices_repository.update_name!(
          device: device,
          name: contract[:name]&.strip.presence || device.sensor_package_name,
        )

        render json: serialize(device), status: :ok
      end

      private

      # Another user's device reads as absent, not forbidden — a 403 would
      # confirm the mac is registered to someone.
      def find_owned_device
        devices_repository.find_airbeam(user_id: current_user.id, mac_address: params[:mac_address])
      end

      def serialize(device)
        last_used_at =
          devices_repository.last_used_at_by_device_id(device_ids: [device.id])[device.id]

        ::Devices::Serializer.new.call(device, last_used_at: last_used_at)
      end

      def devices_repository
        @devices_repository ||= DevicesRepository.new
      end

      def device_not_found
        render_error(DeviceErrorCodes::DEVICE_NOT_FOUND, 'Device not found')
      end
    end
  end
end
