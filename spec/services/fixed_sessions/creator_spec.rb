require 'rails_helper'

RSpec.describe FixedSessions::Creator do
  subject(:creator) { described_class.new }

  let(:user) { create(:user) }
  let(:valid_params) do
    {
      uuid: 'abcdef-1234',
      title: 'Test Session',
      latitude: 40.7128,
      longitude: -74.0060,
      contribute: true,
      device: { mac_address: 'AA:BB:CC:DD:EE:FF', model: 'AirBeamMini' },
      streams: [
        { sensor_name: 'AirBeamMini-PM1', unit_symbol: 'µg/m³' },
        { sensor_name: 'AirBeamMini-PM2.5', unit_symbol: 'µg/m³' },
      ],
    }
  end

  before do
    allow(TimeZoneFinderWrapper.instance).to receive(:time_zone_at).and_return('America/New_York')
    create(:threshold_set, :air_beam_pm1, :default)
    create(:threshold_set, :air_beam_pm2_5, :default)
  end

  describe '#call' do
    it 'returns Success' do
      result = creator.call(data: valid_params, user: user)
      expect(result).to be_success
    end

    it 'creates a FixedSession' do
      expect { creator.call(data: valid_params, user: user) }.to change(FixedSession, :count).by(1)
    end

    it 'stores contribute flag from request' do
      creator.call(data: valid_params.merge(contribute: false), user: user)
      expect(FixedSession.last.contribute).to be false
    end

    it 'defaults is_indoor to false when omitted' do
      creator.call(data: valid_params, user: user)
      expect(FixedSession.last.is_indoor).to be false
    end

    it 'stores is_indoor true when provided' do
      creator.call(data: valid_params.merge(is_indoor: true), user: user)
      expect(FixedSession.last.is_indoor).to be true
    end

    it 'derives time_zone from coordinates when not provided' do
      creator.call(data: valid_params, user: user)
      expect(TimeZoneFinderWrapper.instance)
        .to have_received(:time_zone_at).with(lat: 40.7128, lng: -74.0060)
      expect(FixedSession.last.time_zone).to eq('America/New_York')
    end

    it 'uses the provided time_zone and skips coordinate lookup' do
      creator.call(data: valid_params.merge(time_zone: 'Europe/Warsaw'), user: user)
      expect(FixedSession.last.time_zone).to eq('Europe/Warsaw')
      expect(TimeZoneFinderWrapper.instance).not_to have_received(:time_zone_at)
    end

    describe 'start and end times' do
      around { |example| travel_to(Time.utc(2026, 11, 18, 14, 44, 0, 800_000)) { example.run } }

      it 'stores the session time zone wall clock, west of UTC' do
        creator.call(data: valid_params, user: user)
        session = FixedSession.last

        expect(session.start_time_local).to eq(Time.utc(2026, 11, 18, 9, 44, 0))
        expect(session.end_time_local).to eq(Time.utc(2026, 11, 18, 9, 44, 0))
      end

      it 'stores the session time zone wall clock, east of UTC' do
        creator.call(data: valid_params.merge(time_zone: 'Europe/Warsaw'), user: user)
        session = FixedSession.last

        expect(session.start_time_local).to eq(Time.utc(2026, 11, 18, 15, 44, 0))
        expect(session.end_time_local).to eq(Time.utc(2026, 11, 18, 15, 44, 0))
      end
    end

    it 'creates a Device and links it to the session' do
      expect { creator.call(data: valid_params, user: user) }
        .to change(Device, :count).by(1)
      session = FixedSession.last
      expect(session.device.mac_address).to eq('AA:BB:CC:DD:EE:FF')
    end

    it 'reuses existing Device for same mac_address' do
      creator.call(data: valid_params, user: user)
      expect { creator.call(data: valid_params.merge(uuid: 'other-uuid'), user: user) }
        .not_to change(Device, :count)
    end

    it 'names a new device after its sensor_package_name, ignoring a sent name' do
      # Shipped apps send the session title here; the label is changed only
      # through PATCH /api/v3/devices/:mac_address.
      params = valid_params.deep_merge(device: { name: 'Bedroom' })
      creator.call(data: params, user: user)
      expect(Device.last.name).to eq('AirBeamMini:aa:bb:cc:dd:ee:ff')
      expect(Device.last.name).to eq(Stream.last.sensor_package_name)
    end

    it 'never writes to an existing device row' do
      device = Device.create!(user: user, mac_address: 'AA:BB:CC:DD:EE:FF', model: 'AirBeam3', name: 'Roof')
      params = valid_params.deep_merge(device: { model: 'AirBeamMini', name: 'Session title' })

      expect { creator.call(data: params, user: user) }.not_to(change { device.reload.updated_at })
      expect(device.reload).to have_attributes(model: 'AirBeam3', name: 'Roof')
      expect(FixedSession.last.device).to eq(device)
    end

    it 'does not overwrite device name when name is absent from request' do
      device = Device.create!(user: user, mac_address: 'AA:BB:CC:DD:EE:FF', model: 'AirBeamMini', name: 'Existing Name')
      creator.call(data: valid_params, user: user)
      expect(device.reload.name).to eq('Existing Name')
    end

    it 'gives each user their own device row for one mac_address' do
      other_user = create(:user)

      creator.call(data: valid_params, user: user)
      creator.call(data: valid_params.merge(uuid: SecureRandom.uuid), user: other_user)

      devices = Device.where(mac_address: 'AA:BB:CC:DD:EE:FF')
      expect(devices.count).to eq(2)
      expect(devices.map(&:user_id)).to match_array([user.id, other_user.id])
    end

    it 'writes sensor_package_name as <Model>:<mac>, matching legacy rows' do
      creator.call(data: valid_params, user: user)

      expect(Stream.last.sensor_package_name).to eq('AirBeamMini:aa:bb:cc:dd:ee:ff')
    end

    it 'creates one Stream per requested sensor' do
      expect { creator.call(data: valid_params, user: user) }.to change(Stream, :count).by(2)
    end

    it 'saves proper sensor names and sets sensor_type_id' do
      creator.call(data: valid_params, user: user)
      streams = Stream.last(2)
      expect(streams.map(&:sensor_name)).to match_array(%w[AirBeamMini-PM1 AirBeamMini-PM2.5])
      expect(streams.map(&:sensor_type_id)).to match_array([1, 2])
    end

    it 'returns a session_token in the response' do
      result = creator.call(data: valid_params, user: user)
      expect(result.value[:session_token]).to be_present
      expect(result.value[:session_token]).to eq(FixedSession.last.session_token)
    end

    it 'returns original sensor_name and sensor_type_id in response' do
      result = creator.call(data: valid_params, user: user)
      streams = result.value[:streams]
      expect(streams).to match_array([
        { sensor_name: 'AirBeamMini-PM1', sensor_type_id: 1 },
        { sensor_name: 'AirBeamMini-PM2.5', sensor_type_id: 2 },
      ])
    end

    it 'returns Failure for unsupported sensor name' do
      params = valid_params.merge(streams: [{ sensor_name: 'UnknownSensor-XYZ' }])
      result = creator.call(data: params, user: user)
      expect(result).to be_failure
    end

    it 'returns session_uuid_taken when the uuid is already used (case-insensitive)' do
      existing = create(:fixed_session)
      result = creator.call(data: valid_params.merge(uuid: existing.uuid.upcase), user: user)

      expect(result).to be_failure
      expect(result.errors[:error_code]).to eq('session_uuid_taken')
      expect(result.errors[:message]).to eq(described_class::UUID_TAKEN_MESSAGE)
    end

    it 'creates nothing when the uuid is taken' do
      existing = create(:fixed_session)

      expect { creator.call(data: valid_params.merge(uuid: existing.uuid), user: user) }
        .not_to change(FixedSession, :count)
    end

    it 'maps a raced uuid (model validation) to session_uuid_taken too' do
      allow(FixedSession).to receive(:create!) do
        session = FixedSession.new
        session.errors.add(:uuid, :taken)
        raise ActiveRecord::RecordInvalid, session
      end

      result = creator.call(data: valid_params, user: user)
      expect(result.errors[:error_code]).to eq('session_uuid_taken')
    end

    it 'maps a unique-constraint violation to validation_error without leaking database text' do
      allow_any_instance_of(StreamsRepository).to receive(:create!)
        .and_raise(ActiveRecord::RecordNotUnique, 'PG::UniqueViolation: duplicate key ... idx_streams_session_sensor_type_id')

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_failure
      expect(result.errors[:error_code]).to eq('validation_error')
      expect(result.errors[:message]).to eq('Request conflicts with an existing record')
    end
  end

  describe 'when a concurrent create of the same uuid won the race' do
    # Real races are covered by spec/models/session_uuid_race_spec.rb; the
    # constraint violation is forced here so each branch of the recovery can be
    # asserted on its own.
    def force_race
      allow(FixedSession).to receive(:create!)
        .and_raise(ActiveRecord::RecordNotUnique, 'duplicate key value violates unique constraint')
    end

    let!(:winner) { creator.call(data: valid_params, user: user).value }

    it "returns the winner's session, token and streams" do
      force_race

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_success
      expect(result.value[:session].id).to eq(winner[:session].id)
      expect(result.value[:session_token]).to eq(winner[:session_token])
      expect(result.value[:streams]).to eq(winner[:streams])
    end

    it 'writes no second session, streams or device' do
      force_race

      counts = -> { [Session.count, Stream.count, Device.count] }
      before = counts.call()

      creator.call(data: valid_params, user: user)

      expect(counts.call()).to eq(before)
    end

    it 'keeps failing when nothing was raced' do
      expect(creator.call(data: valid_params, user: user)).to be_failure
    end

    it 'refuses a row bound to a different AirBeam' do
      force_race
      other = Device.create!(user: user, mac_address: 'FF:EE:DD:CC:BB:AA', model: 'AirBeamMini')
      winner[:session].update_columns(device_id: other.id)

      expect(creator.call(data: valid_params, user: user)).to be_failure
    end

    it 'refuses a legacy row with no session_token, rather than answering with null' do
      force_race
      winner[:session].update_columns(session_token: nil)

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_failure
    end

    it 'refuses a legacy row whose streams carry no sensor_type_id' do
      force_race
      Stream.where(session_id: winner[:session].id).update_all(sensor_type_id: nil)

      expect(creator.call(data: valid_params, user: user)).to be_failure
    end

    it 'refuses a row with no streams at all' do
      force_race
      Stream.where(session_id: winner[:session].id).delete_all

      expect(creator.call(data: valid_params, user: user)).to be_failure
    end

    it "never returns another user's session" do
      force_race
      winner[:session].update_columns(user_id: create(:user).id)

      expect(creator.call(data: valid_params, user: user)).to be_failure
    end
  end

  describe 'what the client is told when a create fails' do
    it 'suppresses the PG detail on a conflict it cannot recover from' do
      allow(FixedSession).to receive(:create!).and_raise(
        ActiveRecord::RecordNotUnique,
        'PG::UniqueViolation: duplicate key value violates unique constraint ' \
        '"index_devices_on_user_id_and_mac_address"\nDETAIL:  Key (user_id, mac_address)=(1, AA:BB:CC:DD:EE:FF) already exists.',
      )

      result = creator.call(data: valid_params, user: user)

      expect(result.errors[:message]).to eq('Could not create this session')
      expect(result.errors[:message]).not_to include('duplicate key', 'mac_address', 'DETAIL')
    end

    it 'names the conflict on a sequential duplicate rather than leaking the model message' do
      creator.call(data: valid_params, user: user)

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_failure
      expect(result.errors[:error_code]).to eq('session_uuid_taken')
      expect(result.errors[:message]).to eq(described_class::UUID_TAKEN_MESSAGE)
    end

    it 'tells the client to send thresholds when no default ThresholdSet exists' do
      ThresholdSet.delete_all

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_failure
      expect(result.errors[:error_code]).to eq('validation_error')
      expect(result.errors[:message]).to include('send `thresholds` for this stream')
    end
  end

  describe 'when the database refuses a duplicate uuid' do
    it 'fails rather than raising, once a unique index exists' do
      allow(FixedSession).to receive(:create!).and_raise(
        ActiveRecord::RecordNotUnique, 'duplicate key value violates unique constraint',
      )

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_failure
      expect(result.errors[:error_code]).to eq(FixedSessions::BinaryProtocol::ErrorCodes::INTERNAL_ERROR)
    end
  end
end
