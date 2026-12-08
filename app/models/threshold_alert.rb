class ThresholdAlert < ApplicationRecord
  # 'above' is every row the legacy /api/fixed/threshold_alerts endpoints know
  # about. 'below' rows come only from /api/v3 and the legacy endpoints never
  # show or delete them: the shipped apps match an alert to a stream by
  # sensor_name alone, so a second row for the stream would be read as the
  # stream's 'above' alert and could be deleted by an edit.
  enum direction: { above: 'above', below: 'below' }

  belongs_to :user
  belongs_to :stream

  validates_presence_of :threshold_value, :frequency
  validates :user_id,
            uniqueness: {
              scope: %i[stream_id direction],
              message:
                'Threshold alert already exists for this user, stream and direction',
            }
end
