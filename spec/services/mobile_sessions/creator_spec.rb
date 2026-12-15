require 'rails_helper'

RSpec.describe MobileSessions::Creator do
  subject(:creator) { described_class.new }

  let(:user) { create(:user) }
  let(:valid_params) do
    {
      uuid: 'abcdef-1234',
      title: 'Bike ride',
      time_zone: 'America/New_York',
      contribute: true,
      tag_list: 'commute, bike',
      latitude: 40.7128,
      longitude: -74.0060,
      device: { mac_address: 'AA:BB:CC:DD:EE:FF', model: 'AirBeamMini' },
      streams: [
        { sensor_name: 'AirBeamMini-PM1', unit_symbol: 'µg/m³' },
        { sensor_name: 'AirBeamMini-PM2.5', unit_symbol: 'µg/m³' },
      ],
    }
  end

  before do
    create(:threshold_set, :air_beam_pm1, :default)
    create(:threshold_set, :air_beam_pm2_5, :default)
  end

  describe '#call' do
    it 'returns Success' do
      expect(creator.call(data: valid_params, user: user)).to be_success
    end

    it 'creates a MobileSession' do
      expect { creator.call(data: valid_params, user: user) }.to change(MobileSession, :count).by(1)
    end

    it 'uses the provided time_zone (no coordinate lookup)' do
      creator.call(data: valid_params, user: user)
      expect(MobileSession.last.time_zone).to eq('America/New_York')
    end

    it 'stores contribute flag and tag_list' do
      creator.call(data: valid_params.merge(contribute: false), user: user)
      session = MobileSession.last
      expect(session.contribute).to be false
      expect(session.tag_list).to match_array(%w[commute bike])
    end

    it 'stores session latitude/longitude when provided' do
      creator.call(data: valid_params, user: user)
      session = MobileSession.last
      expect(session.latitude).to eq(40.7128)
      expect(session.longitude).to eq(-74.0060)
    end

    it 'leaves start/end times NULL until the first measurements arrive' do
      creator.call(data: valid_params, user: user)
      session = MobileSession.last
      expect(session.start_time_local).to be_nil
      expect(session.end_time_local).to be_nil
    end

    it 'marks the session as outdoor' do
      creator.call(data: valid_params, user: user)
      expect(MobileSession.last.is_indoor).to be false
    end

    it 'ignores params outside the schema (contract strips them)' do
      contract = Api::CreateMobileSessionContract.new.call(
        valid_params.merge(uuid: SecureRandom.uuid, is_indoor: true, version: 7, start_time: '2026-08-01T10:00:00Z'),
      )
      expect(contract).to be_success
      expect(contract.to_h.keys).not_to include(:is_indoor, :version, :start_time)
    end

    it 'is excluded from map search until it has measurements' do
      creator.call(data: valid_params, user: user)
      expect(MobileSession.filter_({})).to be_empty
    end

    it 'creates a Device and links it to the session' do
      expect { creator.call(data: valid_params, user: user) }.to change(Device, :count).by(1)
      expect(MobileSession.last.device.mac_address).to eq('AA:BB:CC:DD:EE:FF')
    end

    it 'reuses existing Device for same mac_address' do
      creator.call(data: valid_params, user: user)
      expect { creator.call(data: valid_params.merge(uuid: 'other-uuid'), user: user) }
        .not_to change(Device, :count)
    end

    it 'gives each user their own device row for one mac_address' do
      other_user = create(:user)

      creator.call(data: valid_params, user: user)
      creator.call(data: valid_params.merge(uuid: SecureRandom.uuid), user: other_user)

      devices = Device.where(mac_address: 'AA:BB:CC:DD:EE:FF')
      expect(devices.count).to eq(2)
      expect(devices.map(&:user_id)).to match_array([user.id, other_user.id])
    end

    it 'never reuses another user\'s device row' do
      other_user = create(:user)
      foreign = create(:device, user: other_user, mac_address: 'AA:BB:CC:DD:EE:FF', name: 'Their AirBeam')

      creator.call(data: valid_params.deep_merge(device: { name: 'My AirBeam' }), user: user)

      expect(foreign.reload.name).to eq('Their AirBeam')
      expect(MobileSession.last.device.user_id).to eq(user.id)
    end

    it 'names a new device after its sensor_package_name, ignoring a sent name' do
      # The label is changed only through PATCH /api/v3/devices/:mac_address.
      params = valid_params.deep_merge(device: { name: 'My AirBeam' })
      creator.call(data: params, user: user)
      expect(Device.last.name).to eq('AirBeamMini:aa:bb:cc:dd:ee:ff')
      expect(Device.last.name).to eq(Stream.last.sensor_package_name)
    end

    it 'never writes to an existing device row' do
      device = create(:device, user: user, mac_address: 'AA:BB:CC:DD:EE:FF', model: 'AirBeam3', name: 'Backpack')
      params = valid_params.deep_merge(device: { model: 'AirBeamMini', name: 'Session title' })

      expect { creator.call(data: params, user: user) }.not_to(change { device.reload.updated_at })
      expect(device.reload).to have_attributes(model: 'AirBeam3', name: 'Backpack')
      expect(MobileSession.last.device).to eq(device)
    end

    it 'labels a phone-microphone session Builtin, as legacy mic streams read' do
      create(:threshold_set, :phone_microphone, :default)
      params = valid_params.merge(
        device: { mac_address: 'Builtin', model: 'Phone Microphone' },
        streams: [{ sensor_name: 'Phone Microphone', unit_symbol: 'dB' }],
      )

      creator.call(data: params, user: user)

      expect(Stream.last.sensor_package_name).to eq('Builtin')
      expect(Device.last).to have_attributes(mac_address: 'BUILTIN', name: 'Builtin')
    end

    it 'writes sensor_package_name as <Model>:<mac>, matching legacy rows' do
      creator.call(data: valid_params, user: user)

      expect(Stream.last.sensor_package_name).to eq('AirBeamMini:aa:bb:cc:dd:ee:ff')
    end

    it 'creates one Stream per requested sensor with sensor_type_id' do
      expect { creator.call(data: valid_params, user: user) }.to change(Stream, :count).by(2)
      streams = Stream.last(2)
      expect(streams.map(&:sensor_name)).to match_array(%w[AirBeamMini-PM1 AirBeamMini-PM2.5])
      expect(streams.map(&:sensor_type_id)).to match_array([1, 2])
    end

    it 'returns original sensor_name and sensor_type_id in response (no session_token)' do
      result = creator.call(data: valid_params, user: user)
      expect(result.value).not_to have_key(:session_token)
      expect(result.value[:streams]).to match_array([
        { sensor_name: 'AirBeamMini-PM1', sensor_type_id: 1 },
        { sensor_name: 'AirBeamMini-PM2.5', sensor_type_id: 2 },
      ])
    end

    it 'returns session_uuid_taken when the uuid is already used (case-insensitive)' do
      existing = create(:mobile_session)
      result = creator.call(data: valid_params.merge(uuid: existing.uuid.upcase), user: user)

      expect(result).to be_failure
      expect(result.errors[:error_code]).to eq('session_uuid_taken')
      expect(result.errors[:message]).to eq(described_class::UUID_TAKEN_MESSAGE)
    end

    it 'creates nothing when the uuid is taken' do
      existing = create(:mobile_session)

      expect { creator.call(data: valid_params.merge(uuid: existing.uuid), user: user) }
        .not_to change(MobileSession, :count)
    end

    it 'maps a raced uuid (model validation) to session_uuid_taken too' do
      allow(MobileSession).to receive(:create!) do
        session = MobileSession.new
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
      expect(result.errors[:error_code]).to eq('validation_error')
      expect(result.errors[:message]).to eq('Request conflicts with an existing record')
    end

    it 'names the conflict on a sequential duplicate rather than leaking the model message' do
      creator.call(data: valid_params, user: user)

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_failure
      expect(result.errors[:error_code]).to eq('session_uuid_taken')
      expect(result.errors[:message]).to eq(described_class::UUID_TAKEN_MESSAGE)
    end

    it 'suppresses the PG detail on a conflict it cannot recover from' do
      allow(MobileSession).to receive(:create!).and_raise(
        ActiveRecord::RecordNotUnique,
        'PG::UniqueViolation: duplicate key value violates unique constraint ' \
        '"index_devices_on_user_id_and_mac_address"\nDETAIL:  Key (user_id, mac_address)=(1, AA:BB:CC:DD:EE:FF) already exists.',
      )

      result = creator.call(data: valid_params, user: user)

      expect(result.errors[:error_code]).to eq('internal_error')
      expect(result.errors[:message]).to eq('Could not create this session')
      expect(result.errors[:message]).not_to include('duplicate key', 'mac_address', 'DETAIL')
    end

    it 'tells the client to retry when a rival insert is still in flight' do
      allow(MobileSession).to receive(:create!).and_raise(ActiveRecord::LockWaitTimeout)

      result = creator.call(data: valid_params, user: user)

      expect(result.errors[:error_code]).to eq('try_again_later')
      expect(result.errors[:message]).to eq('Could not create this session, please retry')
    end

    context 'thresholds' do
      it 'uses the seeded default set when the client sends none' do
        default = ThresholdSet.find_by!(sensor_name: 'AirBeam-PM2.5', is_default: true)

        creator.call(data: valid_params, user: user)

        pm25 = Stream.find_by(sensor_name: 'AirBeamMini-PM2.5')
        expect(pm25.threshold_set_id).to eq(default.id)
      end

      it 'stores client-sent values as their own set' do
        params = valid_params.merge(
          streams: [{ sensor_name: 'AirBeamMini-PM2.5', unit_symbol: 'µg/m³',
                      thresholds: { very_low: 0.0, low: 12.0, medium: 40.0, high: 60.0, very_high: 200.0 } }],
        )

        creator.call(data: params, user: user)

        set = Stream.last.threshold_set
        expect(set.threshold_low).to eq(12.0)
        expect(set.threshold_very_high).to eq(200.0)
        expect(set.is_default).to be_falsey
      end

      it 'reuses the default row when the client sends the default values' do
        default = ThresholdSet.find_by!(sensor_name: 'AirBeam-PM2.5', is_default: true)
        params = valid_params.merge(
          streams: [{ sensor_name: 'AirBeamMini-PM2.5', unit_symbol: 'µg/m³',
                      thresholds: { very_low: 0.0, low: 9.0, medium: 35.0, high: 55.0, very_high: 150.0 } }],
        )

        expect { creator.call(data: params, user: user) }.not_to change(ThresholdSet, :count)
        expect(Stream.last.threshold_set_id).to eq(default.id)
      end

      it 'reuses an existing custom set instead of creating a duplicate' do
        values = { very_low: 0.0, low: 12.0, medium: 40.0, high: 60.0, very_high: 200.0 }
        params = valid_params.merge(
          streams: [{ sensor_name: 'AirBeamMini-PM2.5', unit_symbol: 'µg/m³', thresholds: values }],
        )
        creator.call(data: params, user: user)

        expect {
          creator.call(data: params.merge(uuid: SecureRandom.uuid), user: user)
        }.not_to change(ThresholdSet, :count)
      end

      it 'creates a phone microphone session against the seeded mic default' do
        mic_default = create(:threshold_set, :phone_microphone, :default)
        params = valid_params.merge(
          streams: [{ sensor_name: 'Phone Microphone', unit_symbol: 'dB' }],
        )

        result = creator.call(data: params, user: user)

        expect(result).to be_success
        expect(result.value[:streams]).to eq([{ sensor_name: 'Phone Microphone', sensor_type_id: 6 }])
        expect(Stream.last.threshold_set_id).to eq(mic_default.id)
        expect(Stream.last.measurement_type).to eq('Sound Level')
      end

      it 'returns validation_error when no default exists and no values are sent' do
        ThresholdSet.delete_all
        result = creator.call(data: valid_params, user: user)

        expect(result).to be_failure
        expect(result.errors[:error_code]).to eq('validation_error')
        expect(result.errors[:message]).to match(/no default thresholds exist/)
      end
    end

    context 'custom sensors' do
      let(:custom_stream) do
        { sensor_name: 'Bosch-BMP180', unit_symbol: 'hPa', measurement_type: 'Barometric pressure',
          measurement_short_type: 'hPa', unit_name: 'hectopascals',
          thresholds: { very_low: 950.0, low: 980.0, medium: 1000.0, high: 1020.0, very_high: 1050.0 } }
      end

      it 'stores the client-described metadata verbatim' do
        creator.call(data: valid_params.merge(streams: [custom_stream]), user: user)

        stream = Stream.last
        expect(stream.sensor_name).to eq('Bosch-BMP180')
        expect(stream.measurement_type).to eq('Barometric pressure')
        expect(stream.unit_name).to eq('hectopascals')
        expect(stream.unit_symbol).to eq('hPa')
      end

      it 'allocates a per-session sensor_type_id outside the built-in range' do
        result = creator.call(data: valid_params.merge(streams: [custom_stream]), user: user)

        expect(result.value[:streams]).to eq([{ sensor_name: 'Bosch-BMP180', sensor_type_id: 100 }])
      end

      it 'numbers several custom sensors sequentially, leaving built-ins their fixed ids' do
        params = valid_params.merge(
          streams: [
            { sensor_name: 'AirBeamMini-PM2.5', unit_symbol: 'µg/m³' },
            custom_stream,
            custom_stream.merge(sensor_name: 'ELT-S300', unit_symbol: 'ppm', measurement_type: 'CO2 concentration'),
          ],
        )

        result = creator.call(data: params, user: user)

        expect(result.value[:streams]).to eq([
          { sensor_name: 'AirBeamMini-PM2.5', sensor_type_id: 2 },
          { sensor_name: 'Bosch-BMP180', sensor_type_id: 100 },
          { sensor_name: 'ELT-S300', sensor_type_id: 101 },
        ])
      end

      it 'creates a threshold set from the values sent for the custom sensor' do
        creator.call(data: valid_params.merge(streams: [custom_stream]), user: user)

        set = Stream.last.threshold_set
        expect(set.sensor_name).to eq('Bosch-BMP180')
        expect(set.threshold_very_high).to eq(1050.0)
      end
    end
  end
  describe 'when a concurrent create of the same uuid won the race' do
    # Real races are covered by spec/models/session_uuid_race_spec.rb; the
    # constraint violation is forced here so each branch of the recovery can be
    # asserted on its own.
    def force_race
      allow(MobileSession).to receive(:create!)
        .and_raise(ActiveRecord::RecordNotUnique, 'duplicate key value violates unique constraint')
    end

    let!(:winner) { creator.call(data: valid_params, user: user).value }

    it "returns the winner's session and stream mapping" do
      force_race

      result = creator.call(data: valid_params, user: user)

      expect(result).to be_success
      expect(result.value[:session].id).to eq(winner[:session].id)
      expect(result.value[:streams]).to match_array(winner[:streams])
    end

    # The phone addresses streams by these ids in every binary upload, and a
    # custom sensor's id is allocated per session — the loser must be told the
    # winner's, not the ones its own rolled-back insert would have used.
    it "returns the winner's custom sensor_type_ids" do
      custom = valid_params.merge(
        streams: [{ sensor_name: 'Geiger-CPM', unit_symbol: 'cpm',
                    measurement_type: 'Radiation', measurement_short_type: 'Rad',
                    unit_name: 'counts per minute',
                    thresholds: { very_low: 0.0, low: 10.0, medium: 20.0, high: 30.0, very_high: 40.0 } }],
      )
      first = creator.call(data: custom.merge(uuid: SecureRandom.uuid), user: user).value
      creator.call(data: custom, user: user)
      allow(MobileSession).to receive(:create!)
        .and_raise(ActiveRecord::RecordNotUnique, 'duplicate key value violates unique constraint')

      result = creator.call(data: custom, user: user)

      expect(result).to be_success
      expect(result.value[:streams].map { |s| s[:sensor_type_id] })
        .to eq(result.value[:session].streams.map(&:sensor_type_id))
      expect(first[:streams].first[:sensor_type_id])
        .to eq(described_class::CUSTOM_SENSOR_TYPE_ID_RANGE.first)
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

    it 'refuses a row bound to a different phone' do
      force_race
      other = Device.create!(user: user, mac_address: 'FF:EE:DD:CC:BB:AA', model: 'AirBeamMini')
      winner[:session].update_columns(device_id: other.id)

      expect(creator.call(data: valid_params, user: user)).to be_failure
    end

    # A mobile session carries no session_token, so this is the marker that a row
    # came from this endpoint rather than from a legacy SessionBuilder upload.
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
end
