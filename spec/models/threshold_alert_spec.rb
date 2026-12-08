require 'rails_helper'

describe ThresholdAlert do
  let(:user) { create(:user) }
  let(:stream) { create(:stream, :fixed, session: create(:fixed_session)) }
  let(:station_stream) { create(:station_stream) }

  def build_alert(**target)
    described_class.new(user: user, threshold_value: 10, frequency: 1, **target)
  end

  it 'is valid on a stream' do
    expect(build_alert(stream: stream)).to be_valid
  end

  it 'is valid on a station stream' do
    expect(build_alert(station_stream: station_stream)).to be_valid
  end

  it 'needs a target' do
    expect(build_alert).not_to be_valid
  end

  it 'refuses both targets at once' do
    expect(build_alert(stream: stream, station_stream: station_stream)).not_to be_valid
  end

  # The CHECK constraint backs the validation up for writes that skip it.
  it 'is refused by the database without a target' do
    alert = build_alert(stream: stream).tap(&:save!)

    expect { alert.update_columns(stream_id: nil) }
      .to raise_error(ActiveRecord::StatementInvalid, /threshold_alerts_one_target_check/)
  end
end
