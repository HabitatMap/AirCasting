require 'rails_helper'

# GET/PUT /api/v3/stations/{uuid}/threshold_alerts — the same request and
# response as the fixed session endpoint, on a government station's streams. The shared
# replace semantics are covered in fixed_session_threshold_alerts_spec.rb;
# this file covers what differs: the lookup, the stored target, and how the
# legacy endpoints see these alerts — under the station stream's uuid, which is
# what a shipped app knows a government station by.
describe 'Threshold alerts on a government station' do
  let(:user) { create(:user) }
  let(:source) { create(:source) }
  let(:station) { create(:station, source: source, title: 'Bklyn - PS274', uuid: SecureRandom.uuid) }
  let(:pm25_config) { create(:stream_configuration, measurement_type: 'PM2.5', unit_symbol: 'µg/m³') }
  let(:ozone_config) { create(:stream_configuration, measurement_type: 'Ozone', unit_symbol: 'ppb') }
  let!(:pm25) { create(:station_stream, source: source, station: station, stream_configuration: pm25_config,
                                         uuid: SecureRandom.uuid) }
  let!(:ozone) { create(:station_stream, source: source, station: station, stream_configuration: ozone_config,
                                          uuid: SecureRandom.uuid) }

  def headers(token: user.authentication_token)
    { 'CONTENT_TYPE' => 'application/json', 'ACCEPT' => 'application/json',
      'Authorization' => "Bearer #{token}" }
  end

  def alerts_path(uuid = station.uuid)
    "/api/v3/stations/#{uuid}/threshold_alerts"
  end

  def put_alerts(alerts, uuid: station.uuid)
    put alerts_path(uuid), params: { alerts: alerts }.to_json, headers: headers
  end

  it 'creates alerts on the station streams, named Government-<type>' do
    put_alerts(
      [{ sensor_name: 'Government-PM2.5',
         above: { threshold_value: 35, frequency: 1 },
         below: { threshold_value: 5, frequency: 24 } }],
    )

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(
      [{ 'sensor_name' => 'Government-PM2.5',
         'above' => { 'threshold_value' => 35.0, 'frequency' => 1 },
         'below' => { 'threshold_value' => 5.0, 'frequency' => 24 } }],
    )
    alerts = ThresholdAlert.where(station_stream: pm25)
    expect(alerts.pluck(:direction)).to contain_exactly('above', 'below')
    expect(alerts.pluck(:stream_id).uniq).to eq([nil])
    expect(alerts.pluck(:session_uuid, :sensor_name).uniq).to eq([[station.uuid, 'Government-PM2.5']])
  end

  it 'accepts an upper-case station uuid and stores it in canonical form' do
    put_alerts([{ sensor_name: 'Government-PM2.5', above: { threshold_value: 35, frequency: 1 } }],
               uuid: station.uuid.upcase)

    expect(response).to have_http_status(:ok)
    expect(ThresholdAlert.where(station_stream: pm25).pluck(:session_uuid)).to eq([station.uuid])
  end

  it 'reads back what was stored, and replaces the whole set' do
    put_alerts([{ sensor_name: 'Government-Ozone', above: { threshold_value: 70, frequency: 1 } }])
    put_alerts([{ sensor_name: 'Government-PM2.5', above: { threshold_value: 35, frequency: 1 } }])

    get alerts_path, headers: headers

    expect(response.parsed_body.map { |entry| entry['sensor_name'] }).to eq(['Government-PM2.5'])
    expect(ThresholdAlert.where(station_stream: ozone)).to be_empty
  end

  it 'refuses a sensor the station does not have with not_found' do
    put_alerts([{ sensor_name: 'Government-NO2', above: { threshold_value: 50, frequency: 1 } }])

    expect(response).to have_http_status(:bad_request)
    field = response.parsed_body.dig('fields', 'alerts', '0', 'sensor_name', 0)
    expect(field['code']).to eq('not_found')
    expect(field['message']).to eq("this station has no 'Government-NO2' stream")
  end

  it 'answers 404 station_not_found for an excluded station' do
    station.update!(excluded_reason: 'temporary')

    get alerts_path, headers: headers

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body['error_code']).to eq('station_not_found')
  end

  it 'answers 404 for a malformed uuid, not 500' do
    get alerts_path('not-a-uuid'), headers: headers

    expect(response).to have_http_status(:not_found)
  end

  # A station stream's uuid is not the station's uuid; only the latter
  # addresses a station.
  it 'answers 404 for a station stream uuid' do
    get alerts_path(pm25.uuid), headers: headers

    expect(response).to have_http_status(:not_found)
  end

  it 'answers 401 without a valid token' do
    get alerts_path, headers: headers(token: 'nope')

    expect(response).to have_http_status(:unauthorized)
  end

  describe 'the legacy /api/fixed/threshold_alerts endpoints' do
    def basic_headers
      { 'ACCEPT' => 'application/json',
        'Authorization' => "Basic #{Base64.strict_encode64("#{user.authentication_token}:X")}" }
    end

    def legacy_create(session_uuid:, sensor_name: 'Government-PM2.5')
      post '/api/fixed/threshold_alerts',
           params: { data: { session_uuid: session_uuid, sensor_name: sensor_name, threshold_value: 35,
                             frequency: 1, timezone_offset: -18_000 } }.to_json,
           headers: basic_headers.merge('CONTENT_TYPE' => 'application/json')
    end

    it 'list a station alert under the station stream uuid, as shipped apps know it' do
      put_alerts([{ sensor_name: 'Government-PM2.5', above: { threshold_value: 35, frequency: 1 } }])

      get '/api/fixed/threshold_alerts', headers: basic_headers

      expect(response.parsed_body).to match(
        [a_hash_including('id' => ThresholdAlert.sole.id, 'session_uuid' => pm25.uuid,
                          'sensor_name' => 'Government-PM2.5', 'threshold_value' => 35.0)],
      )
    end

    it 'do not list a below station alert' do
      put_alerts([{ sensor_name: 'Government-PM2.5', below: { threshold_value: 5, frequency: 1 } }])

      get '/api/fixed/threshold_alerts', headers: basic_headers

      expect(response.parsed_body).to eq([])
    end

    it 'delete an above station alert' do
      put_alerts([{ sensor_name: 'Government-PM2.5', above: { threshold_value: 35, frequency: 1 } }])

      delete "/api/fixed/threshold_alerts/#{ThresholdAlert.sole.id}", headers: basic_headers

      expect(response).to have_http_status(:no_content)
      expect(ThresholdAlert.count).to eq(0)
    end

    it 'refuse to delete a below station alert' do
      put_alerts([{ sensor_name: 'Government-PM2.5', below: { threshold_value: 5, frequency: 1 } }])

      delete "/api/fixed/threshold_alerts/#{ThresholdAlert.sole.id}", headers: basic_headers

      expect(response).to have_http_status(:unauthorized)
      expect(ThresholdAlert.count).to eq(1)
    end

    it 'create on a station stream uuid a station alert, which v3 then shows' do
      legacy_create(session_uuid: pm25.uuid)

      expect(response).to have_http_status(:created)
      alert = ThresholdAlert.sole
      expect(alert.attributes.slice('stream_id', 'station_stream_id', 'session_uuid', 'direction')).to eq(
        'stream_id' => nil, 'station_stream_id' => pm25.id, 'session_uuid' => station.uuid, 'direction' => 'above',
      )

      get alerts_path, headers: headers
      expect(response.parsed_body).to eq(
        [{ 'sensor_name' => 'Government-PM2.5',
           'above' => { 'threshold_value' => 35.0, 'frequency' => 1 }, 'below' => nil }],
      )
    end

    it 'refuse to create a second above alert on a station stream' do
      put_alerts([{ sensor_name: 'Government-PM2.5', above: { threshold_value: 10, frequency: 1 } }])

      legacy_create(session_uuid: pm25.uuid)

      expect(response).to have_http_status(:bad_request)
      expect(ThresholdAlert.count).to eq(1)
    end

    context 'when the legacy gov session has no usable station stream' do
      let(:legacy_session) { create(:fixed_session, uuid: SecureRandom.uuid) }
      let!(:legacy_stream) { create(:stream, :fixed, session: legacy_session, sensor_name: 'Government-PM2.5') }

      it 'create on the legacy stream when no station stream has that uuid' do
        legacy_create(session_uuid: legacy_session.uuid)

        expect(response).to have_http_status(:created)
        expect(ThresholdAlert.sole.stream_id).to eq(legacy_stream.id)
      end

      it 'create on the legacy stream when the station stream has no station' do
        orphan = create(:station_stream, source: source, stream_configuration: pm25_config, uuid: legacy_session.uuid)
        orphan.update_columns(station_id: nil)

        legacy_create(session_uuid: legacy_session.uuid)

        expect(response).to have_http_status(:created)
        expect(ThresholdAlert.sole.stream_id).to eq(legacy_stream.id)
      end
    end

    it 'refuse a sensor the station stream does not measure' do
      legacy_create(session_uuid: pm25.uuid, sensor_name: 'Government-Ozone')

      expect(response).to have_http_status(:bad_request)
      expect(ThresholdAlert.count).to eq(0)
    end
  end
end
