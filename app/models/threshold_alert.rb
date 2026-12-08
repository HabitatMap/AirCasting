class ThresholdAlert < ApplicationRecord
  # 'above' is every row the legacy /api/fixed/threshold_alerts endpoints know
  # about. 'below' rows come only from /api/v3 and the legacy endpoints never
  # show or delete them: the shipped apps match an alert to a stream by
  # sensor_name alone, so a second row for the stream would be read as the
  # stream's 'above' alert and could be deleted by an edit.
  enum direction: { above: 'above', below: 'below' }

  belongs_to :user
  # Exactly one of the two: an AirBeam stream, or a government station stream.
  belongs_to :stream, optional: true
  belongs_to :station_stream, optional: true

  # The legacy /api/fixed/threshold_alerts endpoints serialise session_uuid
  # and the shipped apps decode it as non-null; station alerts stay out.
  scope :on_streams, -> { where.not(stream_id: nil) }
  scope :on_station_streams, -> { where.not(station_stream_id: nil) }

  validates_presence_of :threshold_value, :frequency
  validate :exactly_one_target
  validates :user_id,
            uniqueness: {
              scope: %i[stream_id station_stream_id direction],
              message:
                'Threshold alert already exists for this user, stream and direction',
            }

  private

  def exactly_one_target
    return if stream_id.present? ^ station_stream_id.present?

    errors.add(:base, 'must belong to exactly one of stream, station stream')
  end
end
