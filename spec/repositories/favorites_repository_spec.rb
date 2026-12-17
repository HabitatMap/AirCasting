require 'rails_helper'

describe FavoritesRepository do
  let(:user) { create(:user) }

  describe '#add_on_top' do
    it 'leaves an existing favourite untouched' do
      session = create(:fixed_session, user: user)
      Favorite.create!(user: user, session: session, position: 7)

      subject.add_on_top(user: user, target: { session_id: session.id })

      expect(user.favorites.pluck(:position)).to eq([7])
    end
  end

  describe '#rewrite_positions' do
    it "never touches another user's row, even when its id is passed" do
      mine = Favorite.create!(user: user, session: create(:fixed_session, user: user), position: 1)
      theirs = Favorite.create!(user: create(:user), session: create(:fixed_session), position: 9)

      subject.rewrite_positions(user: user, ids: [theirs.id, mine.id])

      expect(theirs.reload.position).to eq(9)
      expect(mine.reload.position).to eq(1)
    end
  end

  describe '#delete_by_uuid' do
    it 'ignores a malformed uuid instead of raising on the station uuid cast' do
      Favorite.create!(user: user, station: create(:station), position: 1)

      expect(subject.delete_by_uuid(user: user, uuid: 'not-a-uuid')).to eq(0)
      expect(user.favorites.count).to eq(1)
    end
  end
end
