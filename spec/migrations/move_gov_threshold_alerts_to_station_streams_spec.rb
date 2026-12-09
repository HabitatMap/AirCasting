require 'rails_helper'
require Rails.root.join('db/migrate/20261208120100_move_gov_threshold_alerts_to_station_streams')

# The data migration that moves alerts made on a legacy government session
# onto the station stream sharing its uuid.
describe MoveGovThresholdAlertsToStationStreams do
  let(:user) { create(:user) }
  let(:config) { create(:stream_configuration, measurement_type: 'PM2.5', unit_symbol: 'µg/m³') }
  let(:station) { create(:station, uuid: SecureRandom.uuid) }
  let(:station_stream) do
    create(:station_stream, station: station, stream_configuration: config, uuid: SecureRandom.uuid)
  end
  let(:legacy_session) { create(:fixed_session, uuid: station_stream.uuid) }
  let(:legacy_stream) { create(:stream, :fixed, session: legacy_session, sensor_name: 'Government-PM2.5') }

  def alert_on(stream, owner: user, direction: 'above')
    ThresholdAlert.create!(
      user: owner, stream: stream, direction: direction, threshold_value: 1, frequency: 1,
      session_uuid: stream.session.uuid, sensor_name: stream.sensor_name, timezone_offset: -18_000,
    )
  end

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  it 'moves a legacy gov alert onto its station stream, keeping everything else' do
    alert = alert_on(legacy_stream)
    alert.update_columns(last_check_at: 1.hour.ago.change(usec: 0))

    migrate(:up)

    alert.reload
    expect(alert.station_stream_id).to eq(station_stream.id)
    expect(alert.stream_id).to be_nil
    expect([alert.session_uuid, alert.sensor_name, alert.threshold_value]).to eq(
      [station.uuid, 'Government-PM2.5', 1.0],
    )
    expect(alert.last_check_at).to be_present
  end

  it 'leaves an AirBeam alert alone' do
    airbeam = alert_on(create(:stream, :fixed, session: create(:fixed_session), sensor_name: 'AirBeam3-PM2.5'))

    migrate(:up)

    expect(airbeam.reload.stream_id).to be_present
  end

  it 'leaves a gov alert alone when its station stream has no station' do
    station_stream.update_columns(station_id: nil)
    alert = alert_on(legacy_stream)

    migrate(:up)

    expect(alert.reload.stream_id).to eq(legacy_stream.id)
  end

  it 'leaves a gov alert alone when the measurement type does not match' do
    no2 = alert_on(create(:stream, :fixed, session: legacy_session, sensor_name: 'Government-NO2'))

    migrate(:up)

    expect(no2.reload.station_stream_id).to be_nil
  end

  it 'is idempotent and reversible' do
    alert = alert_on(legacy_stream)

    migrate(:up)
    migrate(:up)
    expect(alert.reload.station_stream_id).to eq(station_stream.id)

    migrate(:down)
    alert.reload
    expect(alert.stream_id).to eq(legacy_stream.id)
    expect(alert.station_stream_id).to be_nil
    expect(alert.session_uuid).to eq(legacy_session.uuid)
  end

  it 'rolls back without colliding with an alert re-created on the legacy stream' do
    alert = alert_on(legacy_stream)
    migrate(:up)
    recreated = alert_on(legacy_stream)

    expect { migrate(:down) }.not_to raise_error
    expect(alert.reload.station_stream_id).to eq(station_stream.id)
    expect(recreated.reload.stream_id).to eq(legacy_stream.id)
  end
end
