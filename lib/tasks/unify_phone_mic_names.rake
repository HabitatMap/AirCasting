# Relabels what KMP phone-microphone sessions wrote before the server mapped
# the phone microphone to 'Builtin' (Device#sensor_package_name), so every mic
# stream reads the way legacy Android/iOS mic streams always have:
#
# - streams of sessions recorded with the phone-microphone device (mac
#   `BUILTIN`): `sensor_package_name` 'Phone Microphone:builtin' → 'Builtin'.
#   Legacy apps label 'Builtin' as the phone mic; the public
#   `?sensor_package_name=Builtin` filter finds them; CSV headers match.
# - the phone-microphone device rows' `name` → 'Builtin', their default. The
#   rename endpoint never accepts the phone microphone, so no owner chose these.
#
# Run it after the deploy that ships the mapping; until then new mic sessions
# still write the old label. Idempotent.
#
#   bundle exec rake phone_mic:unify_names DRY_RUN=1
#   bundle exec rake phone_mic:unify_names
#
# Devices' `updated_at` and sessions' `version` are left alone, so a legacy app that
# already downloaded such a session keeps the old label until it downloads it
# afresh (reinstall, sign-out). A single-stream delete from that app then
# matches nothing (`Session#sync` and `delete_session_streams` match the label
# exactly) and the stream stays. Accepted: a mic session has one stream, iOS
# deletes it as the whole session (by uuid), and only users on KMP *and* a
# legacy app who downloaded a KMP mic session are exposed.
#
# Cheap: devices by mac (2 rows on 2026-12-15), then streams through
# index_sessions_on_device_id and index_streams_on_session_id.
namespace :phone_mic do
  desc "Set phone-mic streams' sensor_package_name and device names to 'Builtin'"
  task unify_names: :environment do
    # Interpolated into SET, which takes no bind parameters, so it is checked.
    lock_timeout = ENV.fetch('LOCK_TIMEOUT', '3s')
    unless lock_timeout.match?(/\A\d+\s*(us|ms|s|min|h|d)?\z/)
      abort("LOCK_TIMEOUT must be a Postgres interval such as '3s' or '500ms', got #{lock_timeout.inspect}")
    end

    dry_run = ENV['DRY_RUN'].present?
    builtin = Device::BUILTIN_SENSOR_PACKAGE_NAME

    devices = Device.where(mac_address: Device::PHONE_MICROPHONE_MAC_ADDRESS)
    streams =
      Stream
        .joins(:session)
        .where(sessions: { device_id: devices.select(:id) })
        .where.not(sensor_package_name: builtin)
    names = devices.where('name IS DISTINCT FROM ?', builtin)

    stream_labels = streams.group(:sensor_package_name).count
    stream_total = stream_labels.values.sum
    name_total = names.count

    puts "#{devices.count} phone-microphone devices"
    puts "#{stream_total} streams to relabel to #{builtin.inspect} #{stream_labels.inspect}"
    puts "#{name_total} device names to set to #{builtin.inspect}"

    if stream_total.zero? && name_total.zero?
      puts 'Nothing to unify.'
      next
    end

    if dry_run
      puts 'DRY_RUN set — no rows written.'
      next
    end

    relabelled, renamed =
      ActiveRecord::Base.transaction do
        ActiveRecord::Base.connection.execute("SET LOCAL lock_timeout = '#{lock_timeout}'")
        [
          Stream.where(id: streams.select(:id)).update_all(sensor_package_name: builtin),
          names.update_all(name: builtin),
        ]
      end

    puts "Relabelled #{relabelled} streams, set #{renamed} device names."
  end
end
