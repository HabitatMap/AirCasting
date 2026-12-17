require 'rails_helper'

describe Favorites::Serializer do
  def item(**attributes)
    Favorites::Item.new(
      source: 'airbeam',
      session_type: 'mobile',
      uuid: 'abc',
      title: 'Commute',
      provider: 'jane',
      latitude: nil,
      longitude: nil,
      time_zone: 'UTC',
      device_model: nil,
      is_indoor: false,
      tag_list: '',
      is_active: false,
      is_available: true,
      streams: [],
      **attributes,
    )
  end

  it 'sends a session without a title as an empty string, never null' do
    expect(subject.call([item(title: nil)]).sole[:title]).to eq('')
  end

  it 'rounds values and sends a stream without a reading as null' do
    streams = [
      Favorites::StreamItem.new(id: 1, sensor_name: 'A', parameter: 'PM', unit_symbol: 'µg/m³',
                                last_value: 8.6, last_measured_at: Time.utc(2026, 12, 1)),
      Favorites::StreamItem.new(id: 2, sensor_name: 'B', parameter: 'PM', unit_symbol: 'µg/m³',
                                average_value: 13.4),
    ]

    json = subject.call([item(streams: streams)]).sole[:streams]

    expect(json.map { |s| s.slice(:last_measurement, :average_value) }).to eq(
      [
        { last_measurement: { value: 9, time: Time.utc(2026, 12, 1).to_i * 1_000 }, average_value: nil },
        { last_measurement: nil, average_value: 13 },
      ],
    )
  end
end
