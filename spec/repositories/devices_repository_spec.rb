require 'rails_helper'

describe DevicesRepository do
  subject { described_class.new }

  let(:user) { create(:user) }
  let(:other_user) { create(:user) }

  describe '#find_airbeam' do
    it 'matches the mac case-insensitively, ignoring surrounding whitespace' do
      device = create(:device, user: user, mac_address: 'CC8DA2692E7C')

      expect(subject.find_airbeam(user_id: user.id, mac_address: ' cc8da2692e7c ')).to eq(device)
    end

    it 'does not return another user\'s device' do
      create(:device, user: other_user, mac_address: 'CC8DA2692E7C')

      expect(subject.find_airbeam(user_id: user.id, mac_address: 'CC8DA2692E7C')).to be_nil
    end

    it 'does not return the phone-microphone row' do
      create(:device, user: user, mac_address: 'Builtin', model: 'Phone Microphone')

      expect(subject.find_airbeam(user_id: user.id, mac_address: 'Builtin')).to be_nil
    end

    it 'returns nil for a blank mac' do
      create(:device, user: user, mac_address: 'CC8DA2692E7C')

      expect(subject.find_airbeam(user_id: user.id, mac_address: '  ')).to be_nil
      expect(subject.find_airbeam(user_id: user.id, mac_address: nil)).to be_nil
    end
  end

  describe '#airbeams_for_user' do
    it 'returns the user\'s AirBeams by id, with or without sessions' do
      first = create(:device, user: user, mac_address: 'CC8DA2692E7C')
      second = create(:device, user: user, mac_address: 'A1B2C3D4E5F6')
      create(:mobile_session, user: user, device: second)
      create(:device, user: other_user, mac_address: 'B1B2C3D4E5F6')

      expect(subject.airbeams_for_user(user_id: user.id).to_a).to eq([first, second])
    end

    it 'includes every AirBeam model and leaves out the phone microphone and other hardware' do
      ab2 = create(:device, user: user, model: 'AirBeam2')
      ab3 = create(:device, user: user, model: 'AirBeam3')
      mini = create(:device, user: user, model: 'AirBeamMini')
      create(:device, user: user, mac_address: 'Builtin', model: 'Phone Microphone')
      create(:device, user: user, model: 'CustomSensor')

      expect(subject.airbeams_for_user(user_id: user.id).to_a).to eq([ab2, ab3, mini])
    end
  end

  describe '#last_used_at_by_device_id' do
    def session_for(device, end_time_local:, time_zone: 'UTC', type: :mobile_session)
      create(type, user: device.user, device: device, time_zone: time_zone, end_time_local: end_time_local)
    end

    it 'returns each device\'s newest end_time_local as a real UTC instant' do
      device = create(:device, user: user, mac_address: 'CC8DA2692E7C')
      session_for(device, end_time_local: Time.utc(2026, 12, 1, 12), time_zone: 'Europe/Warsaw')
      session_for(device, end_time_local: Time.utc(2026, 12, 5, 12), time_zone: 'Europe/Warsaw', type: :fixed_session)

      expect(subject.last_used_at_by_device_id(device_ids: [device.id])).to eq(
        device.id => Time.utc(2026, 12, 5, 11),
      )
    end

    it 'compares sessions across zones by instant, not by wall clock' do
      device = create(:device, user: user, mac_address: 'CC8DA2692E7C')
      # 20:00 in New York (01:00 UTC next day) is later than 23:00 in Warsaw (22:00 UTC).
      session_for(device, end_time_local: Time.utc(2026, 12, 1, 23), time_zone: 'Europe/Warsaw')
      session_for(device, end_time_local: Time.utc(2026, 12, 1, 20), time_zone: 'America/New_York')

      expect(subject.last_used_at_by_device_id(device_ids: [device.id])).to eq(
        device.id => Time.utc(2026, 12, 2, 1),
      )
    end

    it 'reads an unknown zone as UTC instead of failing' do
      device = create(:device, user: user, mac_address: 'CC8DA2692E7C')
      session_for(device, end_time_local: Time.utc(2026, 12, 1, 10), time_zone: 'Not/AZone')

      expect(subject.last_used_at_by_device_id(device_ids: [device.id])).to eq(
        device.id => Time.utc(2026, 12, 1, 10),
      )
    end

    it 'leaves out devices with no session or no measurements yet' do
      idle = create(:device, user: user, mac_address: 'CC8DA2692E7C')
      unfed = create(:device, user: user, mac_address: 'A1B2C3D4E5F6')
      session_for(unfed, end_time_local: nil)

      expect(subject.last_used_at_by_device_id(device_ids: [idle.id, unfed.id])).to eq({})
    end

    it 'answers only for the devices asked about' do
      asked = create(:device, user: user, mac_address: 'CC8DA2692E7C')
      other = create(:device, user: user, mac_address: 'A1B2C3D4E5F6')
      session_for(asked, end_time_local: Time.utc(2026, 12, 1, 10))
      session_for(other, end_time_local: Time.utc(2026, 12, 2, 10))

      expect(subject.last_used_at_by_device_id(device_ids: [asked.id]).keys).to eq([asked.id])
    end
  end

  describe '#update_name!' do
    it 'writes the name' do
      device = create(:device, user: user, mac_address: 'CC8DA2692E7C', name: 'Old')

      subject.update_name!(device: device, name: 'Backpack')

      expect(device.reload.name).to eq('Backpack')
    end
  end
end
