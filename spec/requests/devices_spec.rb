require 'rails_helper'

# GET /api/v3/devices and PATCH /api/v3/devices/:mac_address — the AirBeam
# management screen. Every AirBeam the user owns is listed — not the phone
# microphone; rename is the only way `devices.name` is written.
describe 'Devices API (v3)' do
  let(:user) { create(:user) }

  def bearer(token = user.authentication_token) = { 'Authorization' => "Bearer #{token}" }

  def rename(mac_address, token: user.authentication_token, **body)
    patch "/api/v3/devices/#{mac_address}", params: body.to_json,
          headers: bearer(token).merge('Content-Type' => 'application/json')
  end

  describe 'GET /api/v3/devices' do
    it 'lists the caller\'s devices by newest measurement first, as a UTC instant' do
      older = create(:device, user: user, mac_address: 'CC8DA2692E7C', model: 'AirBeamMini', name: 'Backpack')
      newer = create(:device, user: user, mac_address: 'A1B2C3D4E5F6', model: 'AirBeam3')
      # end_time_local is the local wall clock: 12:00 in Warsaw is 11:00 UTC.
      create(:mobile_session, user: user, device: older, time_zone: 'Europe/Warsaw',
                              end_time_local: Time.utc(2026, 12, 1, 12))
      create(:mobile_session, user: user, device: older, time_zone: 'Europe/Warsaw',
                              end_time_local: Time.utc(2026, 12, 5, 12))
      create(:fixed_session, user: user, device: newer, time_zone: 'UTC',
                             end_time_local: Time.utc(2026, 12, 10, 8))

      get '/api/v3/devices', headers: bearer

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        [
          { 'mac_address' => 'A1B2C3D4E5F6', 'model' => 'AirBeam3', 'name' => nil,
            'last_used_at' => Time.utc(2026, 12, 10, 8).to_i * 1_000 },
          { 'mac_address' => 'CC8DA2692E7C', 'model' => 'AirBeamMini', 'name' => 'Backpack',
            'last_used_at' => Time.utc(2026, 12, 5, 11).to_i * 1_000 },
        ],
      )
    end

    it 'lists devices with no measurements last, with a null last_used_at' do
      idle = create(:device, user: user, mac_address: 'A1B2C3D4E5F6', model: 'AirBeam3')
      used = create(:device, user: user, mac_address: 'CC8DA2692E7C', model: 'AirBeamMini')
      create(:mobile_session, user: user, device: used, time_zone: 'UTC', end_time_local: Time.utc(2026, 12, 1, 10))

      get '/api/v3/devices', headers: bearer

      expect(response.parsed_body.map { |d| [d['mac_address'], d['last_used_at']] }).to eq(
        [
          [used.mac_address, Time.utc(2026, 12, 1, 10).to_i * 1_000],
          [idle.mac_address, nil],
        ],
      )
    end

    it 'orders devices with the same last_used_at, and those never used, by id' do
      at = Time.utc(2026, 12, 1, 10)
      first_used = create(:device, user: user, mac_address: 'CC8DA2692E7C')
      first_idle = create(:device, user: user, mac_address: 'B1B2C3D4E5F6')
      second_used = create(:device, user: user, mac_address: 'A1B2C3D4E5F6')
      second_idle = create(:device, user: user, mac_address: 'D1B2C3D4E5F6')
      create(:mobile_session, user: user, device: second_used, time_zone: 'UTC', end_time_local: at)
      create(:mobile_session, user: user, device: first_used, time_zone: 'UTC', end_time_local: at)

      get '/api/v3/devices', headers: bearer

      expect(response.parsed_body.map { |d| d['mac_address'] }).to eq(
        [first_used, second_used, first_idle, second_idle].map(&:mac_address),
      )
    end

    it 'leaves out the phone microphone' do
      mic = create(:device, user: user, mac_address: 'Builtin', model: 'Phone Microphone')
      create(:mobile_session, user: user, device: mic)

      get '/api/v3/devices', headers: bearer

      expect(response.parsed_body).to eq([])
    end

    it 'never lists another user\'s devices' do
      other = create(:user)
      create(:mobile_session, user: other, device: create(:device, user: other))

      get '/api/v3/devices', headers: bearer

      expect(response.parsed_body).to eq([])
    end

    it 'requires authentication' do
      get '/api/v3/devices', headers: bearer('invalid')

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body['error_code']).to eq('unauthorized')
    end
  end

  describe 'PATCH /api/v3/devices/:mac_address' do
    let!(:device) { create(:device, user: user, mac_address: 'CC8DA2692E7C', model: 'AirBeamMini') }

    it 'sets the name and returns the device' do
      create(:mobile_session, user: user, device: device, time_zone: 'UTC', end_time_local: Time.utc(2026, 12, 5, 10))

      rename('CC8DA2692E7C', name: 'Backpack')

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        'mac_address' => 'CC8DA2692E7C', 'model' => 'AirBeamMini', 'name' => 'Backpack',
        'last_used_at' => Time.utc(2026, 12, 5, 10).to_i * 1_000,
      )
      expect(device.reload.name).to eq('Backpack')
    end

    it 'renames a device that has no session yet, with a null last_used_at' do
      rename('CC8DA2692E7C', name: 'Backpack')

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['last_used_at']).to be_nil
    end

    it 'matches the mac in any case' do
      rename('cc8da2692e7c', name: 'Backpack')

      expect(response).to have_http_status(:ok)
      expect(device.reload.name).to eq('Backpack')
    end

    it 'addresses a colon-separated id' do
      colon = create(:device, user: user, mac_address: 'AA:BB:CC:DD:EE:FF')

      rename('AA:BB:CC:DD:EE:FF', name: 'Roof')

      expect(response).to have_http_status(:ok)
      expect(colon.reload.name).to eq('Roof')
    end

    it 'strips surrounding whitespace' do
      rename('CC8DA2692E7C', name: '  Backpack  ')

      expect(device.reload.name).to eq('Backpack')
    end

    it 'resets the name to <Model>:<mac> with null, an empty string or only whitespace' do
      [nil, '', '   '].each do |value|
        device.update!(name: 'Backpack')

        rename('CC8DA2692E7C', name: value)

        expect(response).to have_http_status(:ok)
        expect(device.reload.name).to eq('AirBeamMini:cc8da2692e7c')
        expect(response.parsed_body['name']).to eq('AirBeamMini:cc8da2692e7c')
      end
    end

    it 'leaves model and mac_address alone' do
      rename('CC8DA2692E7C', name: 'Backpack', model: 'AirBeam3', mac_address: '000000000000')

      expect(device.reload).to have_attributes(model: 'AirBeamMini', mac_address: 'CC8DA2692E7C')
    end

    it 'never touches the streams\' sensor_package_name' do
      session = create(:mobile_session, user: user, device: device)
      stream = create(:stream, session: session, sensor_package_name: 'AirBeamMini:cc8da2692e7c')

      rename('CC8DA2692E7C', name: 'Backpack')

      expect(stream.reload.sensor_package_name).to eq('AirBeamMini:cc8da2692e7c')
    end

    it 'refuses a missing name key' do
      rename('CC8DA2692E7C')

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body['error_code']).to eq('validation_error')
      expect(response.parsed_body.dig('fields', 'name', 0, 'code')).to eq('missing')
    end

    it 'refuses a name over 64 characters' do
      rename('CC8DA2692E7C', name: 'x' * 65)

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body.dig('fields', 'name', 0)).to include('code' => 'too_long', 'params' => { 'max' => 64 })
      expect(device.reload.name).to be_nil
    end

    it 'answers device_not_found for an unknown mac' do
      rename('000000000000', name: 'Backpack')

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body['error_code']).to eq('device_not_found')
    end

    it 'answers device_not_found for the phone microphone' do
      mic = create(:device, user: user, mac_address: 'Builtin', model: 'Phone Microphone')

      rename('Builtin', name: 'My phone')

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body['error_code']).to eq('device_not_found')
      expect(mic.reload.name).to be_nil
    end

    it 'answers device_not_found for another user\'s device' do
      other = create(:user)
      theirs = create(:device, user: other, mac_address: 'A1B2C3D4E5F6')

      rename('A1B2C3D4E5F6', name: 'Mine now')

      expect(response).to have_http_status(:not_found)
      expect(theirs.reload.name).to be_nil
    end

    it 'requires authentication' do
      rename('CC8DA2692E7C', name: 'Backpack', token: 'invalid')

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
