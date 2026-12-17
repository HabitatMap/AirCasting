require 'rails_helper'

describe Favorite do
  let(:user) { create(:user) }
  let(:session) { create(:fixed_session) }
  let(:station) { create(:station) }

  it 'refuses a row pointing at both a session and a station, or at neither' do
    expect {
      described_class.create!(user: user, session: session, station: station, position: 1)
    }.to raise_error(ActiveRecord::StatementInvalid, /favorites_one_target_check/)

    expect {
      described_class.create!(user: user, position: 1)
    }.to raise_error(ActiveRecord::StatementInvalid, /favorites_one_target_check/)
  end

  it 'refuses the same session or station twice for one user' do
    described_class.create!(user: user, session: session, position: 1)
    described_class.create!(user: user, station: station, position: 2)

    expect {
      described_class.create!(user: user, session: session, position: 3)
    }.to raise_error(ActiveRecord::RecordNotUnique)
    expect {
      described_class.create!(user: user, station: station, position: 3)
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'lets two users favourite the same session' do
    described_class.create!(user: user, session: session, position: 1)

    expect {
      described_class.create!(user: create(:user), session: session, position: 1)
    }.not_to raise_error
  end

  describe 'cascades' do
    it 'goes with its session, its station and its user' do
      on_session = described_class.create!(user: user, session: session, position: 1)
      on_station = described_class.create!(user: user, station: station, position: 2)
      other = described_class.create!(user: create(:user), session: create(:mobile_session), position: 1)

      FixedSessions::Destroyer.new.call(session: session)
      expect(described_class.exists?(on_session.id)).to be(false)

      station.delete
      expect(described_class.exists?(on_station.id)).to be(false)

      other.user.destroy!
      expect(described_class.exists?(other.id)).to be(false)
    end
  end

  describe '.ordered' do
    it 'puts the highest position first, the newest row first on a tie' do
      low = described_class.create!(user: user, session: session, position: 1)
      high = described_class.create!(user: user, station: station, position: 5)
      tie = described_class.create!(user: user, session: create(:fixed_session), position: 1)

      expect(user.favorites.ordered).to eq([high, tie, low])
    end
  end
end
