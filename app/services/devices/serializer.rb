module Devices
  # One device as GET /api/v3/devices and PATCH /api/v3/devices/:mac_address
  # return it.
  #
  # `last_used_at` is the newest measurement time across the device's sessions,
  # as an epoch-ms UTC instant (the v3 convention); nil when it has none. See
  # DevicesRepository#last_used_at_by_device_id.
  class Serializer
    def call(device, last_used_at:)
      {
        mac_address: device.mac_address,
        model: device.model,
        name: device.name,
        last_used_at: last_used_at && (last_used_at.to_f * 1_000).to_i,
      }
    end
  end
end
