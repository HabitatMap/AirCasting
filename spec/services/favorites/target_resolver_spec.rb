require 'rails_helper'

describe Favorites::TargetResolver do
  let(:user) { create(:user) }
  let(:someone) { create(:user) }

  def resolve(uuid)
    subject.call(user: user, uuid: uuid)
  end

  describe 'fixed sessions' do
    it "resolves the caller's own, private and indoor included" do
      own = create(:fixed_session, user: user, contribute: false, is_indoor: true)

      expect(resolve(own.uuid)).to eq(session_id: own.id)
    end

    it "resolves someone else's public outdoor session" do
      other = create(:fixed_session, user: someone)
      create(:stream, session: other)

      expect(resolve(other.uuid)).to eq(session_id: other.id)
    end

    it 'matches the uuid case-insensitively' do
      own = create(:fixed_session, user: user, uuid: 'AbC-123')

      expect(resolve('abc-123')).to eq(session_id: own.id)
    end

    it "refuses someone else's private or indoor session, as Explore does" do
      private_one = create(:fixed_session, user: someone, contribute: false)
      indoor = create(:fixed_session, user: someone, is_indoor: true)
      [private_one, indoor].each { |session| create(:stream, session: session) }

      expect(resolve(private_one.uuid)).to be_nil
      expect(resolve(indoor.uuid)).to be_nil
    end

    it 'refuses a session written by the legacy government ingest' do
      gov_user = create(:user, username: Explore::AirbeamItemsQuery::GOVERNMENT_USERNAMES.first)
      legacy = create(:fixed_session, user: gov_user)
      create(:stream, session: legacy)

      expect(resolve(legacy.uuid)).to be_nil
    end
  end

  describe 'mobile sessions' do
    it "resolves the caller's own, active or finished, contributed or not" do
      active = create(:mobile_session, user: user, contribute: false)
      finished = create(:mobile_session, user: user, finished_at: 1.day.ago)

      expect(resolve(active.uuid)).to eq(session_id: active.id)
      expect(resolve(finished.uuid)).to eq(session_id: finished.id)
    end

    it "refuses someone else's, even a contributed one" do
      other = create(:mobile_session, user: someone, contribute: true)
      create(:stream, session: other)

      expect(resolve(other.uuid)).to be_nil
    end
  end

  describe 'government stations' do
    let(:source) { create(:source) }

    def station(**attributes)
      create(:station, source: source, **attributes).tap do |station|
        create(:station_stream, source: source, station: station)
      end
    end

    it 'resolves a shown station by its uuid' do
      shown = station.reload

      expect(resolve(shown.uuid)).to eq(station_id: shown.id)
    end

    it 'refuses an excluded station and one without a canonical stream' do
      excluded = station(excluded_reason: Station::EXCLUDED_REASONS.values.first).reload
      bare = create(:station, source: source).reload
      create(
        :station_stream,
        source: source,
        station: bare,
        stream_configuration: create(:stream_configuration, measurement_type: 'PM2.5 raw', canonical: false),
      )

      expect(resolve(excluded.uuid)).to be_nil
      expect(resolve(bare.uuid)).to be_nil
    end
  end

  it 'answers nil for an unknown or malformed uuid' do
    expect(resolve(SecureRandom.uuid)).to be_nil
    expect(resolve('not-a-uuid')).to be_nil
  end
end
