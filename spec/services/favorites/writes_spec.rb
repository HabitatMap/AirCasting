require 'rails_helper'

describe 'Favorites writes' do
  let(:user) { create(:user) }

  def add(session)
    Favorites::Adder.new.call(user: user, target: { session_id: session.id })
  end

  def remove(session)
    Favorites::Remover.new.call(user: user, uuid: session.uuid)
  end

  def reorder(*uuids)
    Favorites::Reorderer.new.call(user: user, uuids: uuids)
  end

  def order
    FavoritesRepository.new.uuids_by_id(user: user).values
  end

  let(:a) { create(:fixed_session, user: user) }
  let(:b) { create(:fixed_session, user: user) }
  let(:c) { create(:mobile_session, user: user) }

  describe Favorites::Adder do
    it 'puts a new favourite on top without moving the others' do
      add(a)
      add(b)
      positions = user.favorites.pluck(:session_id, :position).to_h

      add(c)

      expect(order).to eq([c.uuid, b.uuid, a.uuid])
      expect(user.favorites.where(session_id: [a.id, b.id]).pluck(:session_id, :position).to_h)
        .to eq(positions)
    end

    it 'puts the first favourite at position 1' do
      add(a)

      expect(user.favorites.sole.position).to eq(1)
    end

    it 'keeps an existing favourite in place when it is added again' do
      add(a)
      add(b)

      expect(add(a)).to be_success
      expect(order).to eq([b.uuid, a.uuid])
      expect(user.favorites.count).to eq(2)
    end

    it 'adds a station' do
      station = create(:station)

      Favorites::Adder.new.call(user: user, target: { station_id: station.id })

      expect(user.favorites.sole).to have_attributes(station_id: station.id, session_id: nil)
    end

    it 'answers not_found when the session is gone before the insert' do
      gone = create(:fixed_session, user: user)
      id = gone.id
      FixedSessions::Destroyer.new.call(session: gone)

      result = Favorites::Adder.new.call(user: user, target: { session_id: id })

      expect(result.errors).to include(error_code: 'not_found')
    end
  end

  describe Favorites::Remover do
    it 'removes one from the middle and leaves the rest in order' do
      [a, b, c].each { |session| add(session) }

      remove(b)

      expect(order).to eq([c.uuid, a.uuid])
    end

    it 'matches the uuid case-insensitively, and succeeds when there is nothing to remove' do
      add(a)

      Favorites::Remover.new.call(user: user, uuid: a.uuid.upcase)
      expect(order).to be_empty
      expect { remove(a) }.not_to raise_error
    end

    it "never removes another user's favourite" do
      Favorite.create!(user: create(:user), session: a, position: 1)

      remove(a)

      expect(Favorite.count).to eq(1)
    end

    it 'removes a station by its uuid' do
      station = create(:station)
      Favorite.create!(user: user, station: station, position: 1)

      Favorites::Remover.new.call(user: user, uuid: station.reload.uuid)

      expect(user.favorites).to be_empty
    end
  end

  describe Favorites::Reorderer do
    before { [a, b, c].each { |session| add(session) } }

    it 'puts the favourites in the order given, top first' do
      reorder(a.uuid, c.uuid, b.uuid)

      expect(order).to eq([a.uuid, c.uuid, b.uuid])
    end

    it 'keeps the ones left out below the listed ones, in their old order' do
      reorder(a.uuid)

      expect(order).to eq([a.uuid, c.uuid, b.uuid])
    end

    it 'ignores uuids that are not favourites, and matches case-insensitively' do
      reorder('no-such-uuid', b.uuid.upcase, a.uuid)

      expect(order).to eq([b.uuid, a.uuid, c.uuid])
    end

    it 'puts a favourite added after the reorder on top of it' do
      reorder(a.uuid, b.uuid, c.uuid)
      d = create(:fixed_session, user: user)

      add(d)

      expect(order).to eq([d.uuid, a.uuid, b.uuid, c.uuid])
    end

    it "leaves another user's order alone" do
      other = create(:user)
      Favorite.create!(user: other, session: a, position: 9)

      reorder(c.uuid, b.uuid, a.uuid)

      expect(Favorite.where(user: other).pluck(:position)).to eq([9])
    end
  end
end
