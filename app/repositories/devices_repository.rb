class DevicesRepository
  # AirBeams only (Device.airbeams): the phone-microphone row is not a device
  # the owner manages. Matched through Device.normalize_mac_address — the same
  # rule the session creators store it with, so the case the client sends does
  # not matter.
  def find_airbeam(user_id:, mac_address:)
    mac_address = Device.normalize_mac_address(mac_address)
    return nil unless mac_address

    Device.airbeams.find_by(user_id: user_id, mac_address: mac_address)
  end

  def airbeams_for_user(user_id:)
    Device.airbeams.where(user_id: user_id).order(:id)
  end

  # { device_id => Time } — the newest measurement time across each device's
  # sessions, as a real UTC instant. A device whose sessions have no
  # measurements yet (or that has no session) is absent from the hash.
  #
  # Read from `sessions.end_time_local`, which ingest only moves forward to the
  # newest measurement's time — fixed and mobile alike — not from
  # `last_measurement_at`, which is when a fixed session last reached us and is
  # NULL on mobile sessions. `end_time_local` is a local wall clock stored as
  # UTC (see Utils.from_local_as_utc), so the max is taken per (device, zone) in
  # SQL and the zones are compared in Ruby after conversion: one row per zone
  # a device has recorded in, and a bad zone name falls back to UTC instead of
  # failing the query as `AT TIME ZONE` would. Through
  # index_sessions_on_device_id.
  def last_used_at_by_device_id(device_ids:)
    Session
      .where(device_id: device_ids)
      .where.not(end_time_local: nil)
      .order(:device_id, :time_zone, end_time_local: :desc)
      .pluck(Arel.sql('DISTINCT ON (device_id, time_zone) device_id'), :time_zone, :end_time_local)
      .each_with_object({}) do |(device_id, time_zone, end_time_local), last_used_at|
        at = Utils.from_local_as_utc(end_time_local, time_zone)
        last_used_at[device_id] = at if last_used_at[device_id].nil? || at > last_used_at[device_id]
      end
  end

  def update_name!(device:, name:)
    device.update!(name: name)
  end
end
