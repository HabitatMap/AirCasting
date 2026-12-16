module Devices
  # The one code the device endpoints add to the shared `Api::ErrorCodes`.
  # Distinct from `not_found` so a client holding a stale mac can tell "this
  # device is not on the server (yet)" from a wrong path.
  module ErrorCodes
    DEVICE_NOT_FOUND = 'device_not_found'
  end
end
