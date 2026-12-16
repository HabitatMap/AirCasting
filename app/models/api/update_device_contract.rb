module Api
  # Renaming a device. `name` is the only editable field and the key is
  # required, so an empty body is a 400 rather than a silent no-op.
  #
  # `null` and `""` both reset the label to the default, `<Model>:<mac>` (the
  # `params` processor turns a blank string into nil for a `maybe` type). Not
  # unique: two AirBeams may share a label.
  #
  # Not editable here: `mac_address` is the address of the resource and `model`
  # belongs to the hardware.
  class UpdateDeviceContract < Dry::Validation::Contract
    MAX_NAME_LENGTH = 64

    params do
      required(:name).maybe(:string, max_size?: MAX_NAME_LENGTH)
    end
  end
end
