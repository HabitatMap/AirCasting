class Device < ApplicationRecord
  # What a phone-microphone stream's `sensor_package_name` reads: legacy
  # Android/iOS write it, both clients test for it exactly, and it is the
  # column default.
  BUILTIN_SENSOR_PACKAGE_NAME = 'Builtin'.freeze
  # KMP registers the phone microphone as a device with id "Builtin" (legacy
  # `MicrophoneDeviceItem.DEFAULT_ID`); this is that id after normalization.
  PHONE_MICROPHONE_MAC_ADDRESS = 'BUILTIN'.freeze

  belongs_to :user
  has_many :sessions

  # `mac_address` is only as good as what the phone can see: Android sends the
  # last octet on some paths, iOS falls back to a value derived from the per-app
  # CoreBluetooth UUID. It is therefore unique per user, never globally.
  validates :mac_address, presence: true, uniqueness: { scope: :user_id }
  validates :model, presence: true

  before_validation :normalize_mac_address

  # AirBeams only — what the AirBeam management screen lists and renames. The
  # phone microphone also has a row (KMP sends mic sessions with `device
  # {mac_address "Builtin", model "Phone Microphone"}`), and `model` is a free
  # string, so custom hardware may too. A prefix, so a new AirBeam model counts
  # without a change here: every client sends `AirBeam2`, `AirBeam3` or
  # `AirBeamMini` (KMP, Android, iOS as of 2026-12). Always reached through
  # `user_id`, so the filter only ever sees one user's few rows.
  scope :airbeams, -> { where("devices.model LIKE 'AirBeam%'") }

  def self.normalize_mac_address(value)
    value.to_s.strip.upcase.presence
  end

  def phone_microphone?
    mac_address == PHONE_MICROPHONE_MAC_ADDRESS
  end

  # What the device's streams carry in `sensor_package_name`, and the device's
  # default `name`, so a device nobody has labelled reads the way its sessions
  # do.
  #
  # An AirBeam: `<Model>:<mac>`, the shape legacy AirBeam streams carry, with the
  # mac lowercased (`mac_address` keeps its upper-case form).
  # The phone microphone: 'Builtin', as every legacy mic stream reads — not
  # `Phone Microphone:builtin`: legacy Android and iOS label a stream as the
  # phone mic only when it reads exactly 'Builtin', and the public
  # `?sensor_package_name=Builtin` filter matches exactly too.
  def sensor_package_name
    return BUILTIN_SENSOR_PACKAGE_NAME if phone_microphone?

    "#{model}:#{mac_address.downcase}"
  end

  private

  def normalize_mac_address
    self.mac_address = self.class.normalize_mac_address(mac_address)
  end
end
