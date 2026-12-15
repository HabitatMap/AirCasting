class Device < ApplicationRecord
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
  # `AirBeamMini` (findings/phone-mic-sessions.md). Always reached through
  # `user_id`, so the filter only ever sees one user's few rows.
  scope :airbeams, -> { where("devices.model LIKE 'AirBeam%'") }

  def self.normalize_mac_address(value)
    value.to_s.strip.upcase.presence
  end

  # `<Model>:<mac>` — the shape every legacy stream row carries in
  # `sensor_package_name`, with the mac lowercased: `mac_address` keeps its
  # upper-case form, but the `Sessions::IndexInteractor` package-name filter
  # lowercases everything after the first separator. Also the device's default
  # `name`, so a device nobody has labelled reads the way its sessions do.
  #
  # `lib/tasks/backfill_device_names.rake` builds the same string in SQL
  # (`model || ':' || LOWER(mac_address)`); change both together.
  def sensor_package_name
    "#{model}:#{mac_address.downcase}"
  end

  private

  def normalize_mac_address
    self.mac_address = self.class.normalize_mac_address(mac_address)
  end
end
