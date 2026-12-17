require 'rails_helper'

describe Favorites::ListQuery do
  let(:user) { create(:user) }
  let(:measured_at) { 1.hour.ago.change(usec: 0) }

  def favorite(position:, session: nil, station: nil)
    Favorite.create!(user: user, session: session, station: station, position: position)
  end

  def fixed_session(**attributes)
    create(
      :fixed_session,
      title: 'Garden',
      latitude: 40.7,
      longitude: -74.0,
      time_zone: 'America/New_York',
      last_measurement_at: 5.minutes.ago,
      tag_list: 'home alaska',
      **attributes,
    )
  end

  def airbeam_stream(session, sensor_name: 'AirBeamMini-PM2.5', average_value: nil)
    create(
      :stream,
      session: session,
      sensor_name: sensor_name,
      measurement_type: 'Particulate Matter',
      unit_symbol: 'µg/m³',
      sensor_package_name: 'AirBeamMini:00189610719f',
      average_value: average_value,
    )
  end

  def reading(stream, value:, at: measured_at)
    create(:fixed_measurement, stream: stream, value: value, time: at, time_with_time_zone: at)
  end

  it 'lists a fixed session with every stream, its current value, tags and device' do
    session = fixed_session(user: user, is_indoor: true, contribute: false)
    pm25 = airbeam_stream(session)
    pm1 = airbeam_stream(session, sensor_name: 'AirBeamMini-PM1')
    reading(pm25, value: 8.4)
    reading(pm1, value: 3.6)
    favorite(session: session, position: 1)

    item = subject.call(user: user).sole

    expect(item).to have_attributes(
      source: 'airbeam',
      session_type: 'fixed',
      uuid: session.uuid,
      title: 'Garden',
      provider: user.username,
      latitude: 40.7,
      longitude: -74.0,
      time_zone: 'America/New_York',
      device_model: 'AirBeamMini',
      is_indoor: true,
      tag_list: 'home alaska',
      is_active: true,
      is_available: true,
    )
    expect(item.streams.map { |s| [s.sensor_name, s.last_value, s.last_measured_at, s.average_value] })
      .to eq(
        [
          ['AirBeamMini-PM1', 3.6, measured_at, nil],
          ['AirBeamMini-PM2.5', 8.4, measured_at, nil],
        ],
      )
  end

  it 'lists an own mobile session with stream averages and no latest value' do
    session = create(
      :mobile_session,
      user: user,
      time_zone: 'Europe/Warsaw',
      latitude: 50.06,
      longitude: 19.94,
      end_time_local: 3.days.ago,
    )
    airbeam_stream(session, average_value: 13.6)
    favorite(session: session, position: 1)

    item = subject.call(user: user).sole

    expect(item).to have_attributes(source: 'airbeam', session_type: 'mobile', is_active: false,
                                     is_available: true, latitude: 50.06, longitude: 19.94)
    expect(item.streams.sole).to have_attributes(average_value: 13.6, last_value: nil,
                                                 last_measured_at: nil)
  end

  it 'calls a mobile session active until it is finished or goes quiet' do
    recording = create(:mobile_session, user: user, time_zone: 'UTC', end_time_local: 5.minutes.ago)
    finished = create(:mobile_session, user: user, time_zone: 'UTC', end_time_local: 5.minutes.ago,
                                       finished_at: 1.minute.ago)
    favorite(session: recording, position: 2)
    favorite(session: finished, position: 1)

    expect(subject.call(user: user).map(&:is_active)).to eq([true, false])
  end

  it 'lists a government station with its newest readings' do
    source = create(:source, full_name: 'US EPA AirNow')
    station = create(:station, source: source, title: 'CCNY', time_zone: 'America/New_York',
                               location: 'SRID=4326;POINT(-73.95 40.82)')
    stream = create(:station_stream, source: source, station: station,
                                     last_measured_at: measured_at, first_measured_at: measured_at)
    create(:station_measurement, station_stream: stream, measured_at: measured_at, value: 7.6)
    favorite(station: station, position: 1)

    item = subject.call(user: user).sole

    expect(item).to have_attributes(
      source: 'government',
      session_type: 'fixed',
      uuid: station.reload.uuid,
      title: 'CCNY',
      provider: 'US EPA AirNow',
      latitude: 40.82,
      longitude: -73.95,
      device_model: nil,
      is_indoor: false,
      tag_list: '',
      is_active: true,
      is_available: true,
    )
    expect(item.streams.sole).to have_attributes(
      sensor_name: 'Government-PM2.5',
      last_value: 7.6,
      last_measured_at: measured_at,
    )
  end

  it 'keeps the order of the positions, highest first' do
    first = fixed_session(user: user)
    second = create(:mobile_session, user: user)
    favorite(session: first, position: 3)
    favorite(session: second, position: 7)

    expect(subject.call(user: user).map(&:uuid)).to eq([second.uuid, first.uuid])
  end

  it 'keeps a dormant session and a stream that never reported' do
    session = fixed_session(user: user, last_measurement_at: 3.days.ago)
    airbeam_stream(session)
    favorite(session: session, position: 1)

    item = subject.call(user: user).sole

    expect(item.is_active).to be(false)
    expect(item.streams.sole).to have_attributes(last_value: nil, last_measured_at: nil)
  end

  it 'lists an excluded station as unavailable, readings kept' do
    source = create(:source)
    station = create(:station, source: source, excluded_reason: Station::EXCLUDED_REASONS.values.first)
    stream = create(:station_stream, source: source, station: station,
                                     last_measured_at: measured_at, first_measured_at: measured_at)
    create(:station_measurement, station_stream: stream, measured_at: measured_at, value: 7.6)
    favorite(station: station, position: 1)

    item = subject.call(user: user).sole

    expect(item).to have_attributes(uuid: station.reload.uuid, is_available: false, is_active: true)
    expect(item.streams.sole).to have_attributes(last_value: 7.6)
  end

  it 'lists a station left with no canonical stream as unavailable, with no streams' do
    source = create(:source)
    station = create(:station, source: source)
    create(:station_stream, source: source, station: station,
                            stream_configuration: create(:stream_configuration, measurement_type: 'PM2.5 raw',
                                                                                canonical: false))
    favorite(station: station, position: 1)

    expect(subject.call(user: user).sole).to have_attributes(is_available: false, streams: [], is_active: false)
  end

  it "lists someone else's session Explore no longer shows as unavailable, withholding its readings" do
    hidden = fixed_session(user: create(:user), contribute: false)
    reading(airbeam_stream(hidden), value: 5)
    favorite(session: hidden, position: 1)

    item = subject.call(user: user).sole

    expect(item).to have_attributes(uuid: hidden.uuid, is_available: false, streams: [], device_model: nil)
  end

  it "keeps someone else's public session available" do
    shown = fixed_session(user: create(:user))
    airbeam_stream(shown)
    favorite(session: shown, position: 1)

    expect(subject.call(user: user).sole.is_available).to be(true)
  end

  it 'narrows to one target with only:' do
    kept = fixed_session(user: user)
    favorite(session: kept, position: 1)
    favorite(session: create(:mobile_session, user: user), position: 2)

    expect(subject.call(user: user, only: { session_id: kept.id }).map(&:uuid)).to eq([kept.uuid])
  end

  it "never lists another user's favourites" do
    session = fixed_session(user: user)
    Favorite.create!(user: create(:user), session: session, position: 1)

    expect(subject.call(user: user)).to be_empty
  end

  it 'reads the whole list in the same number of queries however long it is' do
    add = lambda do |offset|
      2.times do |i|
        fixed = fixed_session(user: user)
        reading(airbeam_stream(fixed), value: 1)
        favorite(session: fixed, position: offset + i)
        favorite(session: create(:mobile_session, user: user).tap { |s| airbeam_stream(s) },
                 position: offset + 10 + i)
      end
    end

    add.call(0)
    short = query_count { subject.call(user: user) }
    add.call(100)
    long = query_count { subject.call(user: user) }

    expect(long).to eq(short)
  end

  def query_count(&block)
    count = 0
    counter = lambda do |*, payload|
      count += 1 unless payload[:name] == 'SCHEMA' || payload[:sql].start_with?('SAVEPOINT', 'RELEASE')
    end
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &block)
    count
  end
end
