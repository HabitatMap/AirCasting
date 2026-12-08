# Moves alerts made on a legacy government session onto the station stream that
# replaced it, so the new app sees them via /api/v3/stations/{uuid}/threshold_alerts.
# Production had exactly one on 2026-12-08: alert 370 → station stream 7810
# (station 3445).
#
# A legacy gov session and its station stream share a uuid. Per alert:
#   stream_id          legacy stream        →  NULL
#   station_stream_id  NULL                 →  the station stream with the session's uuid
#   session_uuid       legacy session uuid  →  that station stream's station uuid
# Everything else stays: sensor_name, settings, last_email_at.
#
# `session_uuid` is the uuid of the group the client addresses, as for AirBeam
# (/fixed_sessions/{uuid}): for gov that is the station (/stations/{uuid}).
#
# Left on the legacy stream: no station stream with that uuid, or it has no
# station (the app could not reach it); it measures another pollutant; or the
# user already has a station alert there in that direction.
# Safe to re-run: a moved alert has no stream_id, so it is not picked up again.
class MoveGovThresholdAlertsToStationStreams < ActiveRecord::Migration[7.0]
  def up
    execute "SET LOCAL lock_timeout = '3s'"

    legacy_gov_alerts.each do |alert|
      legacy_stream = alert.stream
      station_stream = StationStream.find_by(uuid: legacy_stream.session.uuid)
      next unless station_stream&.station
      next unless legacy_stream.sensor_name == "Government-#{station_stream.stream_configuration.measurement_type}"
      next if ThresholdAlert.exists?(user_id: alert.user_id, station_stream_id: station_stream.id,
                                     direction: alert.direction)

      alert.update_columns(stream_id: nil, station_stream_id: station_stream.id,
                           session_uuid: station_stream.station.uuid)
      say "alert #{alert.id}: stream #{legacy_stream.id} → station stream #{station_stream.id}"
    end
  end

  # Moves every station alert back, including any created through v3 after the
  # deploy: a rollback returns to a world without station alerts. The station
  # stream's uuid is still its legacy session's uuid.
  def down
    execute "SET LOCAL lock_timeout = '3s'"

    ThresholdAlert.where.not(station_stream_id: nil).preload(:station_stream).find_each do |alert|
      legacy_session_uuid = alert.station_stream.uuid
      legacy_stream = Stream.joins(:session)
                            .find_by(sessions: { uuid: legacy_session_uuid }, sensor_name: alert.sensor_name)
      next unless legacy_stream
      next if ThresholdAlert.exists?(user_id: alert.user_id, stream_id: legacy_stream.id, direction: alert.direction)

      alert.update_columns(stream_id: legacy_stream.id, station_stream_id: nil, session_uuid: legacy_session_uuid)
    end
  end

  private

  def legacy_gov_alerts
    ThresholdAlert.joins(:stream).where('streams.sensor_name LIKE ?', 'Government-%').preload(stream: :session)
  end
end
