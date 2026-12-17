# Removed by ON DELETE CASCADE from users, sessions and stations, so none of
# them declares `dependent:`.
class Favorite < ApplicationRecord
  belongs_to :user
  belongs_to :session, optional: true
  belongs_to :station, optional: true

  scope :ordered, -> { order(position: :desc, id: :desc) }
end
